import 'dart:convert';

import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patch_host_hooks.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';

const String _stockStart = '''
#!/bin/bash
awg-quick up /opt/amnezia/awg/awg0.conf
tail -f /dev/null
''';

/// A patch that does as it is told, so the runner is what the test is about.
final class _StubPatch implements ServerPatch {
  _StubPatch({
    this.hostHook = '',
    this.hostSchedule,
    this.blocked,
    this.failOnApply = false,
    this.state = ServerPatchState.absent,
  });

  final String containerHook = '#!/bin/sh\ntrue\n';
  final String hostHook;
  final HostSchedule? hostSchedule;
  final PatchFailureReason? blocked;
  final bool failOnApply;
  ServerPatchState state;

  int applied = 0;
  int removed = 0;

  @override
  ServerPatchId get id => ServerPatchId.ipv6;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {DockerContainer.awg2};

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      blocked == null
      ? const PatchPrecheck.ready()
      : PatchPrecheck.blocked(blocked!, detail: '51820');

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    applied++;
    if (failOnApply) {
      throw const SshFailure(SshFailureReason.commandFailed);
    }
    return PatchApplication(
      settings: const {'prefix': 'fd00:1:2'},
      containerHook: containerHook,
      hostHook: hostHook,
      hostSchedule: hostSchedule,
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async => removed++;

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async => state;
}

void main() {
  late FakeSshSession session;
  const runner = ServerPatchRunner();

  ServerPatchContext contextOf(FakeSshSession session) => ServerPatchContext(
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
  );

  setUp(() {
    session = FakeSshSession();
    session.containerFiles[PatchEntrypoint.script] = _stockStart;
    session.answer(
      PatchHostHooks.agentStateCommand,
      stdout: 'true ${PatchHostHooks.agentRevision}\n',
    );
  });

  group('applying', () {
    test('the wrapper, the hook and the hook itself all land', () async {
      final patch = _StubPatch();

      final stored = await runner.apply(patch, contextOf(session));

      expect(stored, {'prefix': 'fd00:1:2'});
      expect(
        session.containerFiles[PatchEntrypoint.script],
        contains(PatchEntrypoint.marker),
      );
      expect(
        session.containerFiles[PatchEntrypoint.hookPath(ServerPatchId.ipv6)],
        isNotNull,
      );
      expect(
        session.commands.any(
          (command) => command.contains(
            'sh ${PatchEntrypoint.hookPath(ServerPatchId.ipv6)}',
          ),
        ),
        isTrue,
      );
    });

    test('twice is the same as once', () async {
      final patch = _StubPatch();

      await runner.apply(patch, contextOf(session));
      final wrapper = session.containerFiles[PatchEntrypoint.script];
      await runner.apply(patch, contextOf(session));

      expect(session.containerFiles[PatchEntrypoint.original], _stockStart);
      expect(session.containerFiles[PatchEntrypoint.script], wrapper);
    });

    test('a machine without the agent gets it started', () async {
      final fresh = FakeSshSession()
        ..containerFiles[PatchEntrypoint.script] = _stockStart
        ..answerEach(PatchHostHooks.agentStateCommand, [
          '',
          'true ${PatchHostHooks.agentRevision}\n',
        ]);

      await runner.apply(_StubPatch(), contextOf(fresh));

      expect(fresh.commands, contains(PatchHostHooks.agentRunCommand));
    });

    test('the host hook is run by the agent, with its schedule', () async {
      final patch = _StubPatch(
        hostHook: '#!/bin/sh\ntrue\n',
        hostSchedule: const EveryMinutes(5),
      );

      await runner.apply(patch, contextOf(session));

      expect(
        session.commands,
        contains(
          PatchHostHooks.runHookCommand(
            PatchHostHooks.hookPath(_container, patch.id),
          ),
        ),
      );
      expect(
        session.uploadedFiles.values.map(utf8.decode),
        contains('every 5\n'),
      );
    });

    test('an agent that will not start takes the patch back', () async {
      final down = FakeSshSession()
        ..containerFiles[PatchEntrypoint.script] = _stockStart
        ..agentStarts = false;
      final patch = _StubPatch(hostHook: '#!/bin/sh\ntrue\n');

      await expectLater(
        runner.apply(patch, contextOf(down)),
        throwsA(const PatchFailure(PatchFailureReason.hostAgentNotRunning)),
      );
      expect(patch.removed, 1);
    });

    test('a blocked patch is refused before anything is done', () async {
      final patch = _StubPatch(blocked: PatchFailureReason.portInUse);

      await expectLater(
        runner.apply(patch, contextOf(session)),
        throwsA(
          const PatchFailure(PatchFailureReason.portInUse, detail: '51820'),
        ),
      );
      expect(patch.applied, 0);
      expect(session.containerFiles[PatchEntrypoint.script], _stockStart);
    });

    test('a failure halfway leaves nothing behind', () async {
      final patch = _StubPatch(failOnApply: true);

      await expectLater(
        runner.apply(patch, contextOf(session)),
        throwsA(const SshFailure(SshFailureReason.commandFailed)),
      );
      expect(patch.removed, 1);
      expect(
        session.commands.any(
          (command) => command.contains(
            'rm -f ${PatchEntrypoint.hookPath(ServerPatchId.ipv6)}',
          ),
        ),
        isTrue,
      );
    });
  });

  test('a container hook is kept on the machine as well', () async {
    final patch = _StubPatch();

    await runner.apply(patch, contextOf(session));

    expect(
      session.commands.any(
        (command) => command.contains(
          PatchHostHooks.containerHookPath(_container, patch.id),
        ),
      ),
      isTrue,
    );
  });

  group('a server an older client patched', () {
    test('its names move before the patch writes anything', () async {
      final patch = _StubPatch();

      await runner.apply(patch, contextOf(session));

      final moved = session.commands.indexWhere(
        (command) => command.contains('legacy_agent=removed'),
      );
      final wrapped = session.commands.indexWhere(
        (command) => command.contains(PatchEntrypoint.hooks),
      );
      expect(moved, isNonNegative);
      expect(wrapped, greaterThan(moved));
      expect(session.scripts.first, legacyContainerMove);
    });

    test('so does its removal', () async {
      await runner.remove(_StubPatch(), contextOf(session));

      expect(session.scripts.first, legacyContainerMove);
    });

    test('a container that is gone still has its patch taken off', () async {
      final patch = _StubPatch();
      session.failWith(
        legacyContainerMove,
        const ServerFailure(ServerFailureReason.containerMissing),
      );

      await runner.remove(patch, contextOf(session));

      expect(patch.removed, 1);
    });
  });

  group('removing', () {
    test('the hook goes, and with the last one the wrapper too', () async {
      final patch = _StubPatch();
      await runner.apply(patch, contextOf(session));

      await runner.remove(patch, contextOf(session));

      expect(patch.removed, 1);
      expect(
        session.commands.any(
          (command) => command.contains(
            'mv ${PatchEntrypoint.original} ${PatchEntrypoint.script}',
          ),
        ),
        isTrue,
      );
    });

    test('another patch still there keeps the wrapper', () async {
      final patch = _StubPatch();
      await runner.apply(patch, contextOf(session));
      session.answer(
        'ls -1 ${PatchEntrypoint.hooks}',
        stdout: 'portForwarding.sh\n',
      );

      await runner.remove(patch, contextOf(session));

      expect(
        session.commands.any(
          (command) => command.contains(
            'mv ${PatchEntrypoint.original} ${PatchEntrypoint.script}',
          ),
        ),
        isFalse,
      );
    });

    test('the copy on the machine goes with the patch', () async {
      final patch = _StubPatch();
      await runner.apply(patch, contextOf(session));

      await runner.remove(patch, contextOf(session));

      expect(
        session.commands.any(
          (command) => command.contains(
            'rm -f ${PatchHostHooks.containerHookPath(_container, patch.id)}',
          ),
        ),
        isTrue,
      );
    });

    test('twice is a clean server, not a failure', () async {
      final patch = _StubPatch();
      await runner.apply(patch, contextOf(session));

      await runner.remove(patch, contextOf(session));
      await runner.remove(patch, contextOf(session));

      expect(patch.removed, 2);
    });

    test('the agent goes when its last hook does', () async {
      final patch = _StubPatch(hostHook: '#!/bin/sh\ntrue\n');
      await runner.apply(patch, contextOf(session));

      await runner.remove(patch, contextOf(session));

      expect(
        session.commands.any(
          (command) =>
              command.contains('docker rm -f ${PatchHostHooks.agentName}'),
        ),
        isTrue,
      );
    });

    test('another hook on the machine keeps the agent', () async {
      final patch = _StubPatch(hostHook: '#!/bin/sh\ntrue\n');
      await runner.apply(patch, contextOf(session));
      session.answer(
        'ls -1 ${PatchHostHooks.directory}',
        stdout: 'verqis-awg-alt.portForwarding.sh\n',
      );

      await runner.remove(patch, contextOf(session));

      expect(
        session.commands.any(
          (command) =>
              command.contains('docker rm -f ${PatchHostHooks.agentName}'),
        ),
        isFalse,
      );
    });
  });

  group('probing', () {
    test('what the patch answers is what the map says', () async {
      final patch = _StubPatch(state: ServerPatchState.applied);

      final states = await runner.probeAll([patch], contextOf(session));

      expect(states, {ServerPatchId.ipv6: ServerPatchState.applied});
    });

    test(
      'a probe that cannot reach the server says so, not «absent»',
      () async {
        final patch = _ThrowingProbe();

        final states = await runner.probeAll([patch], contextOf(session));

        expect(states, {ServerPatchId.ipv6: ServerPatchState.unknown});
      },
    );
  });
}

final class _ThrowingProbe extends _StubPatch {
  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async =>
      throw const SshFailure(SshFailureReason.unreachable);
}
