import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/container_paths.dart';
import 'package:verqis_client/data/install/patches/access_limits_patch.dart';
import 'package:verqis_client/data/install/patches/marked_access_limits.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/access_limit.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';
const AccessLimitsPatch _patch = AccessLimitsPatch();

const String _peerKey = 'ZyXwVu9TsRq8PoNmLkJiHgFeDcBa987654321zyxwv=';
const String _otherKey = 'QwErTy1UiOpAsDfGhJkLzXcVbNm0987654321QwErT=';

const int _gigabyte = 1024 * 1024 * 1024;

const AccessLimitEntry _fifty = (
  limit: AccessLimit(quotaBytes: 50 * _gigabyte, rateKbits: 20000),
  addresses: ['10.8.1.2'],
);

void main() {
  late FakeSshSession session;

  ServerPatchContext contextOf(
    Map<String, AccessLimitEntry> limits, {
    DockerContainer docker = DockerContainer.awg2,
    int? ceiling,
  }) => ServerPatchContext(
    session: session,
    container: const ContainerConfig(
      containerName: _container,
      protocolConfig: OpaqueProtocolConfig(
        server: {},
        client: {},
        protocolName: 'awg',
      ),
    ),
    docker: docker,
    settings: encodeAccessLimits(limits, ceiling: ceiling),
  );

  String inContainer(String path) {
    for (final upload in session.containerUploads.reversed) {
      if (upload.path == path) return upload.text;
    }
    return '';
  }

  /// Equal lists inside a record are not equal, so the halves are compared apart.
  void expectEntry(AccessLimitEntry? actual, AccessLimitEntry wanted) {
    expect(actual?.limit, wanted.limit);
    expect(actual?.addresses, wanted.addresses);
  }

  setUp(() {
    session = FakeSshSession();
    session.answer('command -v systemctl', stdout: '/usr/bin/systemctl\n');
  });

  test('it is offered where an access can be told apart', () {
    expect(_patch.containers, contains(DockerContainer.awg2));
    expect(_patch.containers, contains(DockerContainer.awgAlt));
    // XRay by the mark its core puts on a VLESS user, Shadowsocks gets none.
    expect(_patch.containers, contains(DockerContainer.xray));
    expect(_patch.containers, isNot(contains(DockerContainer.ssXray)));
    expect(_patch.containers, isNot(contains(DockerContainer.openVpn)));
  });

  group('reading the settings', () {
    test('a round trip keeps the ceiling, the period and the address', () {
      final settings = encodeAccessLimits({_peerKey: _fifty});

      expect(decodeAccessLimits(settings).keys, [_peerKey]);
      expectEntry(decodeAccessLimits(settings)[_peerKey], _fifty);
    });

    test('a limit that limits nothing is not a limit', () {
      final settings = encodeAccessLimits({
        _peerKey: (limit: const AccessLimit(), addresses: ['10.8.1.2']),
      });

      expect(decodeAccessLimits(settings), isEmpty);
    });

    test('anything that is not an identifier is dropped', () {
      final settings = encodeAccessLimits({
        _peerKey: _fifty,
        '; rm -rf /': _fifty,
        'ключ': _fifty,
      });

      expect(decodeAccessLimits(settings).keys, [_peerKey]);
    });

    test('anything that is not an address is dropped as well', () {
      final settings = encodeAccessLimits({
        _peerKey: (
          limit: const AccessLimit(rateKbits: 1000),
          addresses: ['10.8.1.2', r'$(reboot)', 'fd42::2'],
        ),
      });

      expect(decodeAccessLimits(settings)[_peerKey]?.addresses, [
        '10.8.1.2',
        'fd42::2',
      ]);
    });

    test('the file is one line per access, ordered', () {
      final text = encodeLimits({
        _peerKey: _fifty,
        _otherKey: (
          limit: const AccessLimit(
            quotaBytes: _gigabyte,
            period: QuotaPeriod.day,
          ),
          addresses: ['10.8.1.3', 'fd42::3'],
        ),
      });

      expect(text.split('\n').first, startsWith(_otherKey));
      expect(
        text,
        contains('$_peerKey ${50 * _gigabyte} month 20000 10.8.1.2'),
      );
      expect(text, contains('$_otherKey $_gigabyte day 0 10.8.1.3 fd42::3'));
      expectEntry(parseLimits(text)[_peerKey], _fifty);
    });

    test('a zero in the file is no ceiling rather than a ceiling of none', () {
      final read = parseLimits('$_peerKey 0 month 20000 10.8.1.2');

      expect(read[_peerKey]?.limit.quotaBytes, isNull);
      expect(read[_peerKey]?.limit.rateKbits, 20000);
    });

    test('the file ends in a newline, because the shell needs one', () {
      // `while read` skips a last line that has no newline.
      expect(encodeLimits({_peerKey: _fifty}), endsWith('10.8.1.2\n'));
      expect(encodeLimits(const {}), isEmpty);
    });

    test('the ceiling of the container rides beside the limits', () {
      final settings = encodeAccessLimits({_peerKey: _fifty}, ceiling: 100000);

      expect(decodeContainerCeiling(settings), 100000);
      expect(decodeAccessLimits(settings).keys, [_peerKey]);
      expect(decodeContainerCeiling(encodeAccessLimits(const {})), isNull);
      expect(
        decodeContainerCeiling(encodeAccessLimits(const {}, ceiling: 0)),
        isNull,
      );
    });

    test('a line that is not a limit is not read as one', () {
      expect(parseLimits('hello there\n\nnope month 0 0\n'), isEmpty);
    });
  });

  group('checking before applying', () {
    test('nothing is asked of the machine when nothing is limited', () async {
      session = FakeSshSession();

      expect((await _patch.precheck(contextOf(const {}))).canApply, isTrue);
      expect(session.commands, isEmpty);
    });

    // The agent container runs the host half, and Docker keeps it running.
    test('a machine without systemd is not refused', () async {
      session = FakeSshSession()..answer('command -v tc', stdout: 'tc=1\n');

      final check = await _patch.precheck(contextOf({_peerKey: _fifty}));

      expect(check.canApply, isTrue);
    });

    test('a container with tc can be shaped', () async {
      session.answer('command -v tc', stdout: 'tc=1\n');

      expect(
        (await _patch.precheck(contextOf({_peerKey: _fifty}))).canApply,
        isTrue,
      );
    });

    test('a container without tc is refused before anything is done', () async {
      session.answer('command -v tc', stdout: 'tc=0\n');

      final check = await _patch.precheck(contextOf({_peerKey: _fifty}));

      expect(check.canApply, isFalse);
      expect(check.blocked, PatchFailureReason.trafficControlMissing);
      expect(session.commands.join(), isNot(contains('apk add')));
    });

    test('a container being applied to is given tc instead', () async {
      // The images are Alpine, and `tc` is one `apk` away.
      session.answerEach('command -v tc', ['tc=0\n', 'tc=1\n']);

      final check = await _patch.precheck(
        contextOf({_peerKey: _fifty}).whileApplying,
      );

      expect(check.canApply, isTrue);
      expect(session.commands.join(), contains('apk add --no-cache iproute2'));
    });

    test('a container that still has no tc after that is refused', () async {
      session.answer('command -v tc', stdout: 'tc=0\n');

      final check = await _patch.precheck(
        contextOf({_peerKey: _fifty}).whileApplying,
      );

      expect(check.blocked, PatchFailureReason.trafficControlMissing);
    });

    test(
      'a container that says nothing is not a container without tc',
      () async {
        final check = await _patch.precheck(contextOf({_peerKey: _fifty}));

        expect(check.blocked, PatchFailureReason.containerUnreachable);
      },
    );

    test('a ceiling alone still asks the container about tc', () async {
      session.answer('command -v tc', stdout: 'tc=0\n');

      final check = await _patch.precheck(contextOf(const {}, ceiling: 100000));

      expect(check.blocked, PatchFailureReason.trafficControlMissing);
    });

    test('a quota without a speed asks nothing about tc', () async {
      final check = await _patch.precheck(
        contextOf({
          _peerKey: (
            limit: const AccessLimit(quotaBytes: _gigabyte),
            addresses: ['10.8.1.2'],
          ),
        }),
      );

      expect(check.canApply, isTrue);
      expect(session.commands.join(), isNot(contains('command -v tc')));
    });
  });

  group('applying', () {
    test(
      'the limits are put beside the scripts, not baked into them',
      () async {
        final applied = await _patch.apply(contextOf({_peerKey: _fifty}));

        expect(inContainer(AccessLimitsPatch.limitsPath), contains(_peerKey));
        expect(
          inContainer(AccessLimitsPatch.sweepPath),
          contains(r'done < "$dir/limits"'),
        );
        expect(
          inContainer(AccessLimitsPatch.sweepPath),
          isNot(contains(_peerKey)),
        );
        expect(applied.containerHook, contains(AccessLimitsPatch.ratePath));
        expect(applied.containerHook, contains(AccessLimitsPatch.sweepPath));
      },
    );

    test('the counter of the interface is read in exact bytes', () async {
      // `show all` answers in human units.
      await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(
        inContainer(AccessLimitsPatch.sweepPath),
        contains(r'awg show "$interface" transfer'),
      );
    });

    test('a counter that went backwards is a restarted interface', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}));

      final sweep = inContainer(AccessLimitsPatch.sweepPath);
      expect(sweep, contains(r'if [ "$seen" -lt "$last" ]; then'));
      expect(sweep, contains(r'used=$((used + seen))'));
      expect(sweep, contains(r'used=$((used + seen - last))'));
    });

    test('an interface that answered nothing changes nothing', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}));

      final sweep = inContainer(AccessLimitsPatch.sweepPath);
      expect(sweep, contains(r'if [ ! -s "$dir/transfer.new" ]; then'));
      expect(sweep, contains('exit 0'));
    });

    test(
      'the exhausted peer is commented out and the interface resynchronised',
      () async {
        await _patch.apply(contextOf({_peerKey: _fifty}));

        final sweep = inContainer(AccessLimitsPatch.sweepPath);
        expect(sweep, contains(r'print "#" lines[i]'));
        expect(sweep, contains('config=/opt/amnezia/awg/awg0.conf'));
        expect(sweep, contains(r'awg syncconf "$interface"'));
        // A WireGuard key carries `+` and `/`, so it is matched as text.
        expect(sweep, contains(r'index($0, key)'));
      },
    );

    test('the period is a calendar mark rather than a span', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}));

      final sweep = inContainer(AccessLimitsPatch.sweepPath);
      expect(sweep, contains(r'month=$(date -u +%Y%m)'));
      expect(sweep, contains(r'day=$(date -u +%Y%m%d)'));
      expect(sweep, contains(r'if [ "$held" != "$mark" ]; then'));
    });

    test('the state is replaced whole rather than edited in place', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(
        inContainer(AccessLimitsPatch.sweepPath),
        contains(r'mv "$dir/state.new" "$dir/state"'),
      );
    });

    test('both families of address are filtered', () async {
      await _patch.apply(
        contextOf({
          _peerKey: (
            limit: const AccessLimit(rateKbits: 20000),
            addresses: ['10.8.1.2', 'fd42::2'],
          ),
        }),
      );

      final rate = inContainer(AccessLimitsPatch.ratePath);
      expect(rate, contains('match ip dst'));
      expect(rate, contains('match ip6 dst'));
      // Downstream is queued, upstream is policed.
      expect(rate, contains('htb default 2'));
      expect(rate, contains('parent ffff:'));
      expect(rate, contains('police rate'));
    });

    test('a ceiling alone is enough to shape the interface', () async {
      final applied = await _patch.apply(contextOf(const {}, ceiling: 100000));

      expect(inContainer(AccessLimitsPatch.ceilingPath).trim(), '100000');
      expect(inContainer(AccessLimitsPatch.limitsPath), isEmpty);
      expect(applied.settings, isNotEmpty);
      expect(
        inContainer(AccessLimitsPatch.ratePath),
        contains(r'total="${ceiling}kbit"'),
      );
    });

    test('a ceiling is written even when there is none', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(inContainer(AccessLimitsPatch.ceilingPath).trim(), '0');
    });

    test('every class hangs off the ceiling', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}, ceiling: 100000));

      final rate = inContainer(AccessLimitsPatch.ratePath);
      expect(rate, contains(r'parent 1:1 classid 1:$class htb'));
      expect(rate, contains('parent 1:1 classid 1:2 htb'));
    });

    test('the ceiling upstream is one policer for everybody', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}, ceiling: 100000));

      final rate = inContainer(AccessLimitsPatch.ratePath);
      expect(rate, contains('tc actions add action police'));
      expect(rate, contains('index 1'));
      expect(rate, contains('conform-exceed pipe'));
      expect(rate, contains('action police index 1'));
    });

    test('an access nobody limited keeps the whole channel', () async {
      await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(
        inContainer(AccessLimitsPatch.ratePath),
        contains('classid 1:1 htb'),
      );
    });

    test('the machine waits for its container before counting', () async {
      final applied = await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(applied.hostHook, contains('docker inspect'));
      expect(applied.hostHook, contains(AccessLimitsPatch.sweepPath));
      expect(applied.hostHook, isNot(contains(AccessLimitsPatch.ratePath)));
    });

    test('the counting ticks in minutes', () async {
      final applied = await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(applied.hostSchedule, const EveryMinutes(5));
    });

    test('applying twice writes the same files', () async {
      final first = await _patch.apply(contextOf({_peerKey: _fifty}));
      final limits = inContainer(AccessLimitsPatch.limitsPath);
      final sweep = inContainer(AccessLimitsPatch.sweepPath);
      final second = await _patch.apply(contextOf({_peerKey: _fifty}));

      expect(second.containerHook, first.containerHook);
      expect(second.hostHook, first.hostHook);
      expect(inContainer(AccessLimitsPatch.limitsPath), limits);
      expect(inContainer(AccessLimitsPatch.sweepPath), sweep);
    });

    test('the last limit taken away leaves nothing to run', () async {
      final applied = await _patch.apply(contextOf(const {}));

      expect(applied.containerHook, isEmpty);
      expect(applied.hostHook, isEmpty);
      expect(applied.settings, isEmpty);
      expect(
        session.commands.join(),
        contains(
          PatchHostHooks.schedulePath(_container, ServerPatchId.accessLimits),
        ),
      );
    });
  });

  group('removing', () {
    test(
      'the schedule, the hook, the classes and the counting all go',
      () async {
        await _patch.remove(contextOf({_peerKey: _fifty}));

        final removal = session.commands.join('\n');
        expect(
          removal,
          contains(
            PatchHostHooks.schedulePath(_container, ServerPatchId.accessLimits),
          ),
        );
        expect(removal, contains('tc qdisc del dev awg0 root'));
        expect(removal, contains('tc qdisc del dev awg0 ingress'));
        expect(removal, contains('tc actions flush action police'));
        expect(removal, contains('rm -rf ${AccessLimitsPatch.directory}'));
      },
    );

    test('removing twice is the same as removing once', () async {
      await _patch.remove(contextOf({_peerKey: _fifty}));
      final first = List<String>.of(session.commands);
      await _patch.remove(contextOf({_peerKey: _fifty}));

      expect(session.commands, [...first, ...first]);
    });

    test('the schedule of one container is not the schedule of another', () {
      expect(
        PatchHostHooks.schedulePath(_container, ServerPatchId.accessLimits),
        isNot(
          PatchHostHooks.schedulePath(
            'amnezia-wireguard',
            ServerPatchId.accessLimits,
          ),
        ),
      );
    });
  });

  group('probing', () {
    test(
      'the hook, the timer and the classes together are the patch',
      () async {
        session.answer('test -f', stdout: 'hook=1\nshaped=1\ntimer=1\n');

        expect(
          await _patch.probe(contextOf({_peerKey: _fifty})),
          ServerPatchState.applied,
        );
      },
    );

    test('a timer without its hook is not applied', () async {
      session.answer('test -f', stdout: 'hook=0\nshaped=0\ntimer=1\n');

      expect(
        await _patch.probe(contextOf({_peerKey: _fifty})),
        ServerPatchState.absent,
      );
    });

    test('classes are asked about only where a speed was set', () async {
      session.answer('test -f', stdout: 'hook=1\nshaped=0\ntimer=1\n');

      expect(
        await _patch.probe(contextOf({_peerKey: _fifty})),
        ServerPatchState.absent,
      );
      expect(
        await _patch.probe(
          contextOf({
            _peerKey: (
              limit: const AccessLimit(quotaBytes: _gigabyte),
              addresses: ['10.8.1.2'],
            ),
          }),
        ),
        ServerPatchState.applied,
      );
    });

    test('a ceiling asks about the classes as a speed does', () async {
      session.answer('test -f', stdout: 'hook=1\nshaped=0\ntimer=1\n');

      expect(
        await _patch.probe(contextOf(const {}, ceiling: 100000)),
        ServerPatchState.absent,
      );
    });

    test('a container that says nothing is not an answer', () async {
      expect(
        await _patch.probe(contextOf({_peerKey: _fifty})),
        ServerPatchState.unknown,
      );
    });
  });

  group('what the counting holds', () {
    test('the stamp, the state and the limits are read off it', () async {
      session.containerFiles[AccessLimitsPatch.stampPath] = '1757462400\n';
      session.containerFiles[AccessLimitsPatch.statePath] =
          '$_peerKey 1024 2048 202609 1757462000 0\n';
      session.containerFiles[AccessLimitsPatch.limitsPath] =
          '$_peerKey ${50 * _gigabyte} month 20000 10.8.1.2\n';
      session.containerFiles[AccessLimitsPatch.ceilingPath] = '100000\n';

      final status = await readAccessLimits(
        session: session,
        container: DockerContainer.awg2,
      );

      expect(
        status.sweptAt,
        DateTime.fromMillisecondsSinceEpoch(1757462400000, isUtc: true),
      );
      expect(status.usage[_peerKey]?.usedBytes, 1024);
      expect(status.usage[_peerKey]?.lastSeenBytes, 2048);
      expect(status.usage[_peerKey]?.exhaustedAt, isNull);
      expect(status.ceiling, 100000);
      expectEntry(status.known[_peerKey], _fifty);
    });

    test('an access that was taken away carries the moment it was', () {
      final usage = parseAccessUsage(
        '$_peerKey 60000 60000 202609 1757462000 1757462100',
      );

      expect(
        usage[_peerKey]?.exhaustedAt,
        DateTime.fromMillisecondsSinceEpoch(1757462100000, isUtc: true),
      );
    });

    test(
      'a container that never counted says so rather than guessing',
      () async {
        final status = await readAccessLimits(
          session: session,
          container: DockerContainer.awg2,
        );

        expect(status.sweptAt, isNull);
        expect(status.usage, isEmpty);
        expect(status.known, isEmpty);
        expect(status.ceiling, isNull);
      },
    );
  });

  group('XRay, counted by mark', () {
    const xray = 'amnezia-xray';
    const client = '4c1bd0f4-8a5f-4d0f-9c1e-0f5f8b6a2c31';
    const AccessLimitEntry quota = (
      limit: AccessLimit(quotaBytes: 5 * _gigabyte, rateKbits: 8000),
      addresses: [],
    );

    ServerPatchContext xrayContext(Map<String, AccessLimitEntry> limits) =>
        ServerPatchContext(
          session: session,
          container: const ContainerConfig(
            containerName: xray,
            protocolConfig: OpaqueProtocolConfig(
              server: {},
              client: {},
              protocolName: 'xray',
            ),
          ),
          docker: DockerContainer.xray,
          settings: encodeAccessLimits(limits),
        );

    String serverConfig(List<Map<String, Object?>> clients) => jsonEncode({
      'inbounds': [
        {
          'protocol': 'vless',
          'settings': {'clients': clients},
        },
      ],
      'outbounds': [
        {'protocol': 'freedom'},
      ],
    });

    Iterable<String> restarts() => session.detachedScripts.where(
      (script) => script.contains('restart $xray'),
    );

    test('a screen that only asks installs nothing', () async {
      session.answer('echo tools=1', stdout: 'tools=0\n');

      final check = await _patch.precheck(xrayContext({client: quota}));

      expect(check.blocked, PatchFailureReason.markCountingToolsMissing);
      expect(session.commands.join(), isNot(contains('apk add')));
    });

    test('a container with the tools is ready', () async {
      session.answer('echo tools=1', stdout: 'tools=1\n');

      final check = await _patch.precheck(xrayContext({client: quota}));

      expect(check.canApply, isTrue);
    });

    test('applying installs the tools', () async {
      session
        ..answer('echo tools=1', stdout: 'tools=0\n')
        ..answer('AMN_PROBE', stdout: 'countable=1\n');

      final check = await _patch.precheck(
        xrayContext({client: quota}).whileApplying,
      );

      expect(check.canApply, isTrue);
      final applied = session.commands.join();
      expect(applied, contains('apk add --no-cache'));
      expect(applied, isNot(contains('rm -rf ${AccessLimitsPatch.directory}')));
    });

    test('a kernel that will not count by mark is refused', () async {
      session
        ..answer('echo tools=1', stdout: 'tools=0\n')
        ..answer('AMN_PROBE', stdout: '');

      final check = await _patch.precheck(
        xrayContext({client: quota}).whileApplying,
      );

      expect(check.blocked, PatchFailureReason.markCountingUnavailable);
      final commands = session.commands.join();
      expect(commands, contains('apk del'));
      expect(commands, contains('rm -rf ${AccessLimitsPatch.directory}'));
    });

    test('an access not yet routed by its mark costs a restart', () async {
      session.containerFiles[xrayContainerPaths.config] = serverConfig([
        {'id': client, 'flow': 'xtls-rprx-vision'},
      ]);

      final applied = await _patch.apply(xrayContext({client: quota}));

      final written = session.containerFiles[xrayContainerPaths.config];
      expect(written, contains('"fwmark":1000000000'));
      expect(written, contains('"outboundTag":"mark-1000000000"'));
      expect(restarts(), isNotEmpty);
      expect(
        inContainer(AccessLimitsPatch.limitsPath),
        '$client 5368709120 month 8000\n',
      );
      expect(applied.hostSchedule, isNotNull);
    });

    test('a container already routed by mark is not restarted', () async {
      session.containerFiles[xrayContainerPaths.config] = withUserMarks(
        serverConfig([
          {'id': client},
        ]),
      );

      await _patch.apply(xrayContext({client: quota}));

      expect(restarts(), isEmpty);
    });

    test('the first limit says whether it restarts', () async {
      session.containerFiles[xrayContainerPaths.config] = serverConfig([
        {'id': client, 'fwmark': 1000000000},
      ]);
      expect(
        await MarkedAccessLimits.restarts(session: session, container: xray),
        isTrue,
      );

      session.containerFiles[xrayContainerPaths.config] = withUserMarks(
        serverConfig([
          {'id': client, 'fwmark': 1000000000},
        ]),
      );
      expect(
        await MarkedAccessLimits.restarts(session: session, container: xray),
        isFalse,
      );
    });

    test('a fork left on the server gives way without a restart', () async {
      session.containerFiles[xrayContainerPaths.config] = withUserMarks(
        serverConfig([
          {'id': client},
        ]),
      );

      await _patch.apply(xrayContext({client: quota}));

      expect(session.commands.join('\n'), contains('/usr/bin/xray.orig'));
      expect(restarts(), isEmpty);
    });

    test('the count is taken before the rules are laid again', () async {
      session.containerFiles[xrayContainerPaths.config] = withUserMarks(
        serverConfig([
          {'id': client},
        ]),
      );

      final applied = await _patch.apply(xrayContext({client: quota}));

      final hook = applied.containerHook;
      final rate = hook.indexOf('sh ${AccessLimitsPatch.ratePath}');
      expect(hook.indexOf('sh ${AccessLimitsPatch.sweepPath}'), lessThan(rate));
      expect(
        hook.lastIndexOf('sh ${AccessLimitsPatch.sweepPath}'),
        greaterThan(rate),
      );
    });

    test('the last limit taken away leaves the container running', () async {
      await _patch.apply(xrayContext(const {}));

      final commands = session.commands.join('\n');
      expect(commands, contains('apk del'));
      expect(commands, contains('rm -rf ${AccessLimitsPatch.directory}'));
      expect(restarts(), isEmpty);
    });

    test('the rules, the hook and the timer are the patch', () async {
      session.answer(
        'echo counted=1',
        stdout: 'hook=1\ncounted=1\nshaped=1\ntimer=1\n',
      );

      expect(
        await _patch.probe(xrayContext({client: quota})),
        ServerPatchState.applied,
      );
    });

    test('rules gone from the container are not the patch', () async {
      session.answer(
        'echo counted=1',
        stdout: 'hook=1\ncounted=0\nshaped=1\ntimer=1\n',
      );

      expect(
        await _patch.probe(xrayContext({client: quota})),
        ServerPatchState.absent,
      );
    });

    test('letting an access back in is a line for the next sweep', () async {
      await MarkedAccessLimits.release(
        session: session,
        container: xray,
        clientId: client,
      );

      final upload = session.containerUploads.single;
      expect(upload.path, MarkedAccessLimits.releasePath);
      expect(upload.text, '$client\n');
      expect(upload.append, isTrue);
    });
  });
}
