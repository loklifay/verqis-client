import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/ssh/server_clock.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const String _xrayContainer = 'amnezia-xray';
const KeyExpiryPatch _patch = KeyExpiryPatch();

const String _peerKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _uuid = '2f1c8b64-5c6a-4a2e-9c1f-0a1b2c3d4e5f';

final DateTime _deadline = DateTime.utc(2026, 9, 10, 23, 59);

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf(
    Map<String, DateTime> deadlines, {
    DockerContainer docker = DockerContainer.awg2,
    int hour = KeyExpiryPatch.defaultSweepHour,
  }) => ServerPatchContext(
    session: session,
    container: ContainerConfig(
      containerName: docker == DockerContainer.xray
          ? _xrayContainer
          : _container,
      protocolConfig: const OpaqueProtocolConfig(
        server: {},
        client: {},
        protocolName: 'awg',
      ),
    ),
    docker: docker,
    settings: encodeKeyExpiry(deadlines, hour: hour),
  );

  String scheduleOnServer() {
    for (final upload in session.containerUploads) {
      if (upload.path == KeyExpiryPatch.schedulePath) return upload.text;
    }
    return '';
  }

  setUp(() {
    session = FakeSshSession();
    session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
  });

  test('it is offered where an access can be taken away again', () {
    expect(_patch.containers, contains(DockerContainer.awg2));
    expect(_patch.containers, contains(DockerContainer.awgAlt));
    expect(_patch.containers, contains(DockerContainer.xray));
    // Nothing here can revoke an OpenVPN certificate.
    expect(_patch.containers, isNot(contains(DockerContainer.openVpn)));
  });

  group('reading the settings', () {
    test('a round trip keeps the deadlines and the hour', () {
      final settings = encodeKeyExpiry({_peerKey: _deadline}, hour: 3);

      expect(decodeKeyExpiryDeadlines(settings), {_peerKey: _deadline});
      expect(decodeKeyExpiryHour(settings), 3);
    });

    test('anything that is not an identifier is dropped', () {
      final settings = encodeKeyExpiry({
        _peerKey: _deadline,
        '; rm -rf /': _deadline,
        'ключ': _deadline,
      });

      expect(decodeKeyExpiryDeadlines(settings).keys, [_peerKey]);
    });

    test('an hour outside the day is brought back into it', () {
      expect(decodeKeyExpiryHour(encodeKeyExpiry(const {}, hour: 40)), 23);
      expect(decodeKeyExpiryHour(const {}), KeyExpiryPatch.defaultSweepHour);
    });

    test('the schedule is one line per access, ordered', () {
      final text = encodeSchedule({
        _uuid: _deadline,
        _peerKey: DateTime.utc(2026, 9, 4),
      });

      expect(text.split('\n').first, endsWith(_uuid));
      expect(text, contains('${_deadline.millisecondsSinceEpoch ~/ 1000}'));
      expect(parseSchedule(text), {
        _peerKey: DateTime.utc(2026, 9, 4),
        _uuid: _deadline,
      });
    });

    test('the schedule ends in a newline, because the shell needs one', () {
      // `while read` skips a last line that has no newline.
      expect(encodeSchedule({_peerKey: _deadline}), endsWith('$_peerKey\n'));
      expect(encodeSchedule(const {}), isEmpty);
    });

    test('a schedule line that is not a deadline is not read as one', () {
      expect(parseSchedule('hello there\n\nnot-a-number $_peerKey\n'), isEmpty);
    });
  });

  group('checking before applying', () {
    // The agent container runs the sweep, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      session = FakeSshSession();

      final check = await _patch.precheck(contextOf({_peerKey: _deadline}));

      expect(check.canApply, isTrue);
    });

    test('nothing is asked of the machine when nothing is due', () async {
      session = FakeSshSession();

      expect((await _patch.precheck(contextOf(const {}))).canApply, isTrue);
      expect(session.commands, isEmpty);
    });

    test('the price of an XRay deadline is named before it is given', () async {
      final check = await _patch.precheck(
        contextOf({_uuid: _deadline}, docker: DockerContainer.xray),
      );

      expect(check.notices, contains(PatchNotice.restartOnExpiry));
    });

    test('the WireGuard family costs nobody a session', () async {
      final check = await _patch.precheck(contextOf({_peerKey: _deadline}));

      expect(check.notices, isEmpty);
    });
  });

  group('applying', () {
    test('the deadlines are put beside the sweep, not baked into it', () async {
      final applied = await _patch.apply(contextOf({_peerKey: _deadline}));

      expect(scheduleOnServer(), contains(_peerKey));
      expect(
        applied.containerHook,
        contains('dir=${KeyExpiryPatch.directory}'),
      );
      expect(applied.containerHook, contains(r'done < "$dir/schedule"'));
      expect(applied.containerHook, isNot(contains(_peerKey)));
    });

    test(
      'the peer is commented out and the interface resynchronised',
      () async {
        final applied = await _patch.apply(contextOf({_peerKey: _deadline}));

        expect(applied.containerHook, contains(r'print "#" lines[i]'));
        expect(
          applied.containerHook,
          contains('config=/opt/amnezia/awg/awg0.conf'),
        );
        expect(applied.containerHook, contains('interface=awg0'));
        expect(applied.containerHook, contains(r'awg syncconf "$interface"'));
        expect(applied.containerHook, contains('date -u +%s'));
      },
    );

    test('the key is matched as text, never as a pattern', () async {
      // A WireGuard key carries `+` and `/`.
      final applied = await _patch.apply(contextOf({_peerKey: _deadline}));

      expect(applied.containerHook, contains(r'index($0, key)'));
    });

    test('the machine waits for its container before asking it', () async {
      final applied = await _patch.apply(contextOf({_peerKey: _deadline}));

      expect(applied.hostHook, contains('docker inspect'));
      expect(
        applied.hostHook,
        contains(PatchEntrypoint.hookPath(ServerPatchId.keyExpiry)),
      );
    });

    test('only the container that has to come back is restarted', () async {
      final wireGuard = await _patch.apply(contextOf({_peerKey: _deadline}));
      final xray = await _patch.apply(
        contextOf({_uuid: _deadline}, docker: DockerContainer.xray),
      );

      expect(wireGuard.hostHook, isNot(contains('docker restart')));
      expect(xray.hostHook, contains('docker restart'));
      expect(xray.hostHook, contains(KeyExpiryPatch.restartPath));
    });

    test('the XRay sweep checks its work before replacing the file', () async {
      final applied = await _patch.apply(
        contextOf({_uuid: _deadline}, docker: DockerContainer.xray),
      );

      expect(applied.containerHook, contains('"inbounds"'));
      expect(applied.containerHook, contains('.bak'));
      expect(applied.containerHook, contains('braces'));
    });

    test(
      'the sweep ticks in minutes, and in days where a restart is the price',
      () async {
        final wireGuard = await _patch.apply(contextOf({_peerKey: _deadline}));
        expect(wireGuard.hostSchedule, const EveryMinutes(5));

        final xray = await _patch.apply(
          contextOf({_uuid: _deadline}, docker: DockerContainer.xray, hour: 3),
        );
        expect(xray.hostSchedule, const DailyAt(3));
      },
    );

    test('applying twice writes the same hook and the same schedule', () async {
      final first = await _patch.apply(contextOf({_peerKey: _deadline}));
      final schedule = scheduleOnServer();
      final second = await _patch.apply(contextOf({_peerKey: _deadline}));

      expect(second.containerHook, first.containerHook);
      expect(second.hostHook, first.hostHook);
      expect(scheduleOnServer(), schedule);
    });

    test('the last deadline taken away leaves nothing to run', () async {
      final applied = await _patch.apply(contextOf(const {}));

      expect(applied.containerHook, isEmpty);
      expect(applied.hostHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(
        session.commands.join(),
        contains(
          PatchHostHooks.schedulePath(_container, ServerPatchId.keyExpiry),
        ),
      );
    });
  });

  group('removing', () {
    test('the schedule, the hook and the sweeping all go', () async {
      await _patch.remove(contextOf({_peerKey: _deadline}));

      final removal = session.commands.join('\n');
      expect(
        removal,
        contains(
          PatchHostHooks.schedulePath(_container, ServerPatchId.keyExpiry),
        ),
      );
      expect(
        removal,
        contains(PatchHostHooks.hookPath(_container, ServerPatchId.keyExpiry)),
      );
      expect(removal, contains('rm -rf ${KeyExpiryPatch.directory}'));
    });

    test('removing twice is the same as removing once', () async {
      await _patch.remove(contextOf({_peerKey: _deadline}));
      final first = List<String>.of(session.commands);
      await _patch.remove(contextOf({_peerKey: _deadline}));

      expect(session.commands, [...first, ...first]);
    });

    test('the schedule of one container is not the schedule of another', () {
      expect(
        PatchHostHooks.schedulePath(_container, ServerPatchId.keyExpiry),
        isNot(
          PatchHostHooks.schedulePath(_xrayContainer, ServerPatchId.keyExpiry),
        ),
      );
    });
  });

  group('probing', () {
    test('the hook and the timer together are the patch', () async {
      session.answer('test -f', stdout: 'hook=1\ntimer=1\n');

      expect(
        await _patch.probe(contextOf({_peerKey: _deadline})),
        ServerPatchState.applied,
      );
    });

    test('a timer without its hook is not applied', () async {
      session.answer('test -f', stdout: 'hook=0\ntimer=1\n');

      expect(
        await _patch.probe(contextOf({_peerKey: _deadline})),
        ServerPatchState.absent,
      );
    });

    test('a container that says nothing is not an answer', () async {
      expect(
        await _patch.probe(contextOf({_peerKey: _deadline})),
        ServerPatchState.unknown,
      );
    });
  });

  group('what the sweeping holds', () {
    test('the stamp and the schedule are read off the container', () async {
      session.containerFiles[KeyExpiryPatch.stampPath] = '1757462400\n';
      session.containerFiles[KeyExpiryPatch.schedulePath] =
          '1757462400 $_peerKey\n';

      final status = await readKeyExpiry(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(
        status.sweptAt,
        DateTime.fromMillisecondsSinceEpoch(1757462400000, isUtc: true),
      );
      expect(status.scheduled.keys, [_peerKey]);
    });

    test('the clock the sweep goes by is read beside them', () async {
      session.answer(serverClockCommand, stdout: '1757466000\n');

      final status = await readKeyExpiry(
        session: session,
        container: DockerContainer.awg2,
        now: () => DateTime.utc(2025, 9, 10),
      );

      expect(status.clockSkew, const Duration(hours: 1));
    });

    test('a container that never swept says so rather than guessing', () async {
      final status = await readKeyExpiry(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(status.sweptAt, isNull);
      expect(status.scheduled, isEmpty);
    });
  });
}
