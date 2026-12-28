import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/patches/access_limits_patch.dart';
import 'package:verqis_client/data/install/patches/key_expiry_patch.dart';
import 'package:verqis_client/data/install/patches/pq_psk_ledger.dart';
import 'package:verqis_client/data/install/patches/probe_responder_patch.dart';
import 'package:verqis_client/data/install/patches/tor_onion_patch.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../server_script_sandbox.dart';
import '../ssh/fake_ssh_session.dart';

const String _container = 'amnezia-awg2';

/// Cut to the two lines that matter: the stock entrypoint never returns.
const String _stockStart = '''
#!/bin/bash
awg-quick up /opt/amnezia/awg/awg0.conf
tail -f /dev/null
''';

void main() {
  late FakeSshSession session;

  setUp(() {
    session = FakeSshSession();
    session.containerFiles[PatchEntrypoint.script] = _stockStart;
  });

  group('putting the wrapper in', () {
    test('the original is kept and the wrapper takes its place', () async {
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );

      expect(session.containerFiles[PatchEntrypoint.original], _stockStart);
      expect(
        session.containerFiles[PatchEntrypoint.script],
        contains(PatchEntrypoint.marker),
      );
    });

    test('the wrapper runs the original in the background and waits', () async {
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );
      final wrapper = session.containerFiles[PatchEntrypoint.script]!;

      expect(wrapper, contains('"\$original" &'));
      expect(wrapper, contains('wait "\$stock"'));
      expect(
        wrapper.indexOf(r'"$original" &'),
        lessThan(wrapper.indexOf('ip link show awg0')),
      );
      expect(
        wrapper.indexOf('ip link show awg0'),
        lessThan(wrapper.indexOf(r'for hook in "$hooks"')),
      );
    });

    test('a second call leaves the original alone', () async {
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );

      expect(session.containerFiles[PatchEntrypoint.original], _stockStart);
      expect(
        session.containerFiles[PatchEntrypoint.script],
        contains(PatchEntrypoint.marker),
      );
    });

    test('a wrapper whose original is gone is refused, not overwritten', () {
      session.containerFiles[PatchEntrypoint.script] =
          '${PatchEntrypoint.marker}\n';

      expect(
        () => installEntrypointWrapper(
          session: session,
          container: _container,
          tunnelInterface: 'awg0',
        ),
        throwsA(const PatchFailure(PatchFailureReason.entrypointDamaged)),
      );
    });

    test('a container that answers nothing is not patched', () {
      session.containerFiles.remove(PatchEntrypoint.script);

      expect(
        () => installEntrypointWrapper(
          session: session,
          container: _container,
          tunnelInterface: 'awg0',
        ),
        throwsA(const PatchFailure(PatchFailureReason.containerUnreachable)),
      );
    });

    test('a reinstalled container has its new original saved', () async {
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );

      const reinstalled = '$_stockStart# a newer upstream\n';
      session.containerFiles[PatchEntrypoint.script] = reinstalled;
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );

      expect(session.containerFiles[PatchEntrypoint.original], reinstalled);
    });

    test('an older wrapper is rewritten and its original kept', () async {
      session.containerFiles[PatchEntrypoint.script] =
          '#!/bin/bash\n${PatchEntrypoint.markerName} 1\nwait\n';
      session.containerFiles[PatchEntrypoint.original] = _stockStart;

      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );

      expect(
        session.containerFiles[PatchEntrypoint.script],
        PatchEntrypoint.wrapper('awg0'),
      );
      expect(session.containerFiles[PatchEntrypoint.original], _stockStart);
    });

    test('a stop runs the stop hooks before the container goes', () async {
      final sandbox = ScriptSandbox.create()
        ..write('opt/verqis/start.sh.orig', r'''
#!/bin/bash
sleep 30 &
echo $! > sleeper
: > started
wait
''')
        ..write('opt/verqis/patches/one.stop', ': > stopped\n')
        ..write(
          'wrapper.sh',
          PatchEntrypoint.wrapper('').replaceAll('/opt/verqis', 'opt/verqis'),
        );

      final run = await sandbox.runFile(r'''
bash wrapper.sh &
wrapper=$!
attempt=0
until [ -f started ] || [ "$attempt" -ge 100 ]; do
  attempt=$((attempt + 1))
  sleep 0.1
done
kill -TERM "$wrapper"
wait "$wrapper"
echo "exit=$?"
kill "$(cat sleeper)" 2>/dev/null
''', interpreter: 'bash');

      expect(sandbox.exists('stopped'), isTrue, reason: run.stdout);
      expect(run.stdout, contains('exit=143'));
    }, skip: sandboxSkip);
  });

  group('taking the wrapper out', () {
    test('the original goes back byte for byte', () async {
      await installEntrypointWrapper(
        session: session,
        container: _container,
        tunnelInterface: 'awg0',
      );
      await removeEntrypointWrapper(session: session, container: _container);

      expect(
        session.commands.last,
        contains('mv ${PatchEntrypoint.original} ${PatchEntrypoint.script}'),
      );
      expect(
        session.commands.last,
        contains('rm -rf ${PatchEntrypoint.hooks}'),
      );
    });

    test('a container that was never patched is left alone', () async {
      await removeEntrypointWrapper(session: session, container: _container);

      expect(
        session.commands.any((command) => command.contains('mv')),
        isFalse,
      );
    });

    test('a wrapper whose original is gone is refused', () {
      session.containerFiles[PatchEntrypoint.script] =
          '${PatchEntrypoint.marker}\n';

      expect(
        () => removeEntrypointWrapper(session: session, container: _container),
        throwsA(const PatchFailure(PatchFailureReason.entrypointDamaged)),
      );
    });
  });

  group('hooks', () {
    test(
      'a hook is written under the id of its patch and made runnable',
      () async {
        await writeEntrypointHook(
          session: session,
          container: _container,
          id: ServerPatchId.ipv6,
          hook: '#!/bin/sh\ntrue\n',
        );

        expect(
          session.containerFiles[PatchEntrypoint.hookPath(ServerPatchId.ipv6)],
          contains('true'),
        );
        expect(session.commands.last, contains('chmod a+x'));
      },
    );

    test('the listing is read back as patch ids', () async {
      session.answer(
        'ls -1 ${PatchEntrypoint.hooks}',
        stdout: 'ipv6.sh\nportForwarding.sh\nsomething-else.sh\n',
      );

      expect(await entrypointHooksOn(session, _container), {
        ServerPatchId.ipv6,
        ServerPatchId.portForwarding,
      });
    });

    test('an empty directory means no patches are left', () async {
      expect(await entrypointHooksOn(session, _container), isEmpty);
    });

    test('the hooks an older client laid are counted where they lie', () async {
      await entrypointHooksOn(session, _container);

      expect(session.commands.single, contains('/opt/amnezia/patches'));
    });
  });

  group('a container an older client patched', () {
    /// The wrapper an older client wrote: the same, under its marker and in
    /// the original's directory.
    final String legacyWrapper = PatchEntrypoint.wrapper('awg0')
        .replaceAll(PatchEntrypoint.marker, PatchEntrypoint.legacyMarker)
        .replaceAll('/opt/verqis/', '/opt/amnezia/');

    Future<(ScriptSandbox, ScriptRun)> moved({bool before = true}) async {
      final sandbox = ScriptSandbox.create();
      if (before) {
        sandbox
          ..write('opt/amnezia/start.sh', legacyWrapper)
          ..write('opt/amnezia/start.sh.orig', _stockStart)
          ..write(
            'opt/amnezia/patches/accessLimits.sh',
            '#!/bin/sh\nsh /opt/amnezia/access-limits/rate.sh\n',
          )
          ..write('opt/amnezia/access-limits/state', 'counted\n')
          ..write(
            'opt/amnezia/access-limits/sweep.sh',
            'dir=/opt/amnezia/access-limits\nledger=/opt/amnezia/pqpsk.ledger\n',
          )
          ..write('opt/amnezia/pqpsk.ledger', 'ephemeral a b\n')
          ..write('opt/amnezia/startup.log', 'up\n')
          ..write('opt/amnezia/awg/awg0.conf', '[Interface]\n');
      } else {
        sandbox.write('opt/amnezia/start.sh', PatchEntrypoint.wrapper('awg0'));
      }
      final run = await sandbox.runFile(
        legacyContainerMove
            .replaceAll('/opt/amnezia', 'opt/amnezia')
            .replaceAll('/opt/verqis', 'opt/verqis'),
      );
      return (sandbox, run);
    }

    test('its wrapper becomes this client\'s first one', () async {
      final (sandbox, run) = await moved();

      expect(
        sandbox.read('opt/amnezia/start.sh'),
        PatchEntrypoint.wrapper(
          'awg0',
        ).replaceAll(PatchEntrypoint.marker, '${PatchEntrypoint.markerName} 1'),
      );
      expect(sandbox.read('opt/verqis/start.sh.orig'), _stockStart);
      expect(run.stdout, contains('layout=moved'));
    }, skip: sandboxSkip);

    test('what the patches keep moves with its state', () async {
      final (sandbox, _) = await moved();

      expect(sandbox.exists('opt/amnezia/access-limits'), isFalse);
      expect(sandbox.read('opt/verqis/access-limits/state'), 'counted\n');
      expect(sandbox.read('opt/verqis/pqpsk.ledger'), 'ephemeral a b\n');
      expect(
        sandbox.read('opt/verqis/access-limits/sweep.sh'),
        'dir=/opt/verqis/access-limits\nledger=/opt/verqis/pqpsk.ledger\n',
      );
      expect(
        sandbox.read('opt/verqis/patches/accessLimits.sh'),
        '#!/bin/sh\nsh /opt/verqis/access-limits/rate.sh\n',
      );
    }, skip: sandboxSkip);

    // The image wrote these, and only a rebuild moves them.
    test('the original\'s files and the image\'s log stay', () async {
      final (sandbox, _) = await moved();

      expect(sandbox.read('opt/amnezia/awg/awg0.conf'), '[Interface]\n');
      expect(sandbox.read('opt/amnezia/startup.log'), 'up\n');
    }, skip: sandboxSkip);

    test('a container already moved is left as it is', () async {
      final (_, run) = await moved(before: false);

      expect(run.stdout, isEmpty);
    }, skip: sandboxSkip);

    test('a wrapper that would not move is not wrapped again', () async {
      session.containerFiles[PatchEntrypoint.script] = legacyWrapper;

      await expectLater(
        installEntrypointWrapper(
          session: session,
          container: _container,
          tunnelInterface: 'awg0',
        ),
        throwsA(
          isA<PatchFailure>().having(
            (failure) => failure.reason,
            'reason',
            PatchFailureReason.entrypointDamaged,
          ),
        ),
      );
      expect(session.scripts, contains(legacyContainerMove));
      expect(session.containerFiles[PatchEntrypoint.original], isNull);
    });

    test('the hooks run again once the layout moved', () async {
      session.answer('echo layout=moved', stdout: 'layout=moved\n');

      await adoptLegacyContainerLayout(session, _container);

      expect(session.commands, contains(contains('#/opt/amnezia/(patches|')));
      expect(
        session.commands,
        contains(contains('/opt/verqis/host-patches/$_container.*.sh')),
      );
      expect(
        session.scripts,
        contains(contains('for hook in ${PatchEntrypoint.hooks}/*.sh')),
      );
    });

    test('nothing more happens in a container with nothing to move', () async {
      await adoptLegacyContainerLayout(session, _container);

      expect(session.commands, isEmpty);
      expect(session.scripts, [legacyContainerMove]);
    });

    test('every place a patch keeps inside is one the move knows', () {
      for (final path in [
        PatchEntrypoint.original,
        PatchEntrypoint.hooks,
        AccessLimitsPatch.directory,
        KeyExpiryPatch.directory,
        TorOnionPatch.directory,
        ProbeResponderPatch.scriptPath,
        ProbeResponderPatch.pidPath,
        pqPskLedgerPath,
      ]) {
        expect(
          legacyContainerEntries,
          contains(path.substring('/opt/verqis/'.length)),
          reason: path,
        );
      }
    });
  });
}
