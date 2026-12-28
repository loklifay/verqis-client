import '../../core/errors.dart';
import '../../domain/server/server_patch.dart';
import '../ssh/ssh_session.dart';
import 'legacy_names.dart';
import 'patch_host_hooks.dart';

/// The stock `start.sh` rebuilds its rules at every start, so a wrapper runs it
/// untouched and then re-runs whatever is in [hooks].
abstract final class PatchEntrypoint {
  /// The original's entrypoint, so the wrapper stands where it stood.
  static const String script = '$legacyVerqisDirectory/start.sh';
  static const String original = '$verqisDirectory/start.sh.orig';
  static const String hooks = '$verqisDirectory/patches';

  static const String markerName = '# verqis patch entrypoint';

  /// Bump the number only when an older wrapper must be replaced. A wrapper
  /// under an older number is rewritten in place, its original kept.
  static const String marker = '$markerName 2';

  /// What an older client's wrapper carries. [adoptLegacyContainerLayout]
  /// moves it to the first number of [markerName], the wrapper it equals.
  static const String legacyMarker = '# amnezia-client patch entrypoint 1';

  static String hookPath(ServerPatchId id) => '$hooks/${id.wireName}.sh';

  /// Run when the container is stopped, while its network namespace lasts.
  static String stopHookPath(ServerPatchId id) => '$hooks/${id.wireName}.stop';

  /// [tunnelInterface] is empty for a container that raises none. The original
  /// never returns, so it runs in the background. `tini` hands the stop signal
  /// to this script alone, the rest of the container dies once it exits.
  static String wrapper(String tunnelInterface) =>
      '''
#!/bin/bash
$marker
#
# Written by the Verqis client. The stock entrypoint is $original;
# this file runs it and re-applies the patches on top.

original=$original
hooks=$hooks

if [ ! -s "\$original" ]; then
  echo "patch entrypoint: \$original is missing"
  exit 1
fi

stop() {
  for script in "\$hooks"/*.stop; do
    [ -f "\$script" ] || continue
    sh "\$script" || echo "patch entrypoint: \$script failed"
  done
  exit 143
}

chmod a+x "\$original" 2>/dev/null
"\$original" &
stock=\$!
trap stop TERM INT

${tunnelInterface.isEmpty ? '' : '''
# The hooks add to what the original sets up, so they wait for the interface it
# raises. Sixty seconds is far past `up` on a server that works at all, and
# giving up here still leaves the tunnel running.
attempt=0
while [ "\$attempt" -lt 60 ]; do
  ip link show $tunnelInterface > /dev/null 2>&1 && break
  attempt=\$((attempt + 1))
  sleep 1
done
'''}

for hook in "\$hooks"/*.sh; do
  [ -f "\$hook" ] || continue
  sh "\$hook" || echo "patch entrypoint: \$hook failed"
done

wait "\$stock"
''';
}

/// An older client's wrapper is moved over before it is read.
Future<String> _currentEntrypoint(SshSession session, String container) async {
  final current = await session.readTextFromContainer(
    container,
    PatchEntrypoint.script,
  );
  if (!current.contains(PatchEntrypoint.legacyMarker)) return current;
  await adoptLegacyContainerLayout(session, container);
  final adopted = await session.readTextFromContainer(
    container,
    PatchEntrypoint.script,
  );
  // Saved as the original, a wrapper left unmoved would run its hooks twice.
  if (adopted.contains(PatchEntrypoint.legacyMarker)) {
    throw const PatchFailure(PatchFailureReason.entrypointDamaged);
  }
  return adopted;
}

Future<bool> _isEntrypointWrapped(SshSession session, String container) async =>
    (await _currentEntrypoint(
      session,
      container,
    )).contains(PatchEntrypoint.markerName);

/// Idempotent. The original is saved and read back before anything is
/// overwritten, or the container may never come up again.
Future<void> installEntrypointWrapper({
  required SshSession session,
  required String container,
  required String tunnelInterface,
}) async {
  final current = await _currentEntrypoint(session, container);

  if (current.contains(PatchEntrypoint.markerName)) {
    final saved = await session.readTextFromContainer(
      container,
      PatchEntrypoint.original,
    );
    if (saved.isEmpty) {
      throw const PatchFailure(PatchFailureReason.entrypointDamaged);
    }
    if (!current.contains(PatchEntrypoint.marker)) {
      await session.uploadTextToContainer(
        container,
        PatchEntrypoint.wrapper(tunnelInterface),
        PatchEntrypoint.script,
      );
    }
  } else {
    if (current.isEmpty) {
      throw const PatchFailure(PatchFailureReason.containerUnreachable);
    }
    // After a reinstall this is a fresh stock script, so the old copy goes.
    await session.uploadTextToContainer(
      container,
      current,
      PatchEntrypoint.original,
    );
    final saved = await session.readTextFromContainer(
      container,
      PatchEntrypoint.original,
    );
    if (saved != current) {
      throw const PatchFailure(PatchFailureReason.entrypointDamaged);
    }
    await session.uploadTextToContainer(
      container,
      PatchEntrypoint.wrapper(tunnelInterface),
      PatchEntrypoint.script,
    );
  }

  await session.run(
    'sudo docker exec -i $container sh -c '
    '"mkdir -p ${PatchEntrypoint.hooks} && '
    'chmod a+x ${PatchEntrypoint.script} ${PatchEntrypoint.original}"',
  );
}

Future<void> removeEntrypointWrapper({
  required SshSession session,
  required String container,
}) async {
  if (!await _isEntrypointWrapped(session, container)) return;

  final saved = await session.readTextFromContainer(
    container,
    PatchEntrypoint.original,
  );
  if (saved.isEmpty) {
    throw const PatchFailure(PatchFailureReason.entrypointDamaged);
  }

  await session.run(
    'sudo docker exec -i $container sh -c '
    '"mv ${PatchEntrypoint.original} ${PatchEntrypoint.script} && '
    'chmod a+x ${PatchEntrypoint.script} && '
    'rm -rf ${PatchEntrypoint.hooks}"',
  );
}

Future<void> writeEntrypointHook({
  required SshSession session,
  required String container,
  required ServerPatchId id,
  required String hook,
}) async {
  await session.uploadTextToContainer(
    container,
    hook,
    PatchEntrypoint.hookPath(id),
  );
  await session.run(
    'sudo docker exec -i $container '
    'chmod a+x ${PatchEntrypoint.hookPath(id)}',
  );
}

/// An empty [hook] takes an earlier one away.
Future<void> writeEntrypointStopHook({
  required SshSession session,
  required String container,
  required ServerPatchId id,
  required String hook,
}) async {
  if (hook.isEmpty) {
    await session.run(
      'sudo docker exec -i $container '
      'rm -f ${PatchEntrypoint.stopHookPath(id)}',
    );
    return;
  }
  await session.uploadTextToContainer(
    container,
    hook,
    PatchEntrypoint.stopHookPath(id),
  );
}

Future<void> removeEntrypointHook({
  required SshSession session,
  required String container,
  required ServerPatchId id,
}) async {
  await session.run(
    'sudo docker exec -i $container rm -f ${PatchEntrypoint.hookPath(id)} '
    '${PatchEntrypoint.stopHookPath(id)}',
  );
}

/// An older client's hooks count where they still lie.
Future<Set<ServerPatchId>> entrypointHooksOn(
  SshSession session,
  String container,
) async {
  final result = await session.run(
    'sudo docker exec -i $container ls -1 ${PatchEntrypoint.hooks} '
    '${legacyPathOf(PatchEntrypoint.hooks)}',
  );
  return _idsIn(result.stdout);
}

Set<ServerPatchId> _idsIn(String listing) => {
  for (final line in listing.split('\n'))
    if (ServerPatchId.fromWireName(line.trim().replaceAll('.sh', ''))
        case final ServerPatchId id)
      id,
};

/// What older clients kept under [legacyVerqisDirectory] inside a container.
/// Each patch's own place under [verqisDirectory] carries the same name.
const List<String> legacyContainerEntries = [
  'patches',
  'start.sh.orig',
  'access-limits',
  'key-expiry',
  'managed-rules',
  'tor-onion',
  'probe-responder.py',
  'probe-responder.pid',
  'pqpsk.ledger',
];

/// Rewrites a path of [legacyContainerEntries] to its current place.
final String _entriesRewrite =
    "-e 's#$legacyVerqisDirectory/"
    "(${legacyContainerEntries.map((entry) => entry.replaceAll('.', r'\.')).join('|')})"
    "#$verqisDirectory/\\1#g'";

const String _layoutMoved = 'layout=moved';

/// Moves what an older client left in [container] to [verqisDirectory], with
/// the wrapper, the hooks and their copies rewritten to match, and reruns the
/// hooks. What this client already wrote there wins.
Future<void> adoptLegacyContainerLayout(
  SshSession session,
  String container,
) async {
  final moved = await session.runScriptInContainer(
    container,
    legacyContainerMove,
    shell: 'sh',
  );
  if (!moved.stdout.contains(_layoutMoved)) return;

  final hostHooks = '${PatchHostHooks.directory}/$container.*.sh';
  final hostCopies = '${PatchHostHooks.containerDirectory}/$container.*.sh';
  await session.run(
    'sudo sh -c ${quoteForShell('''
for file in $hostHooks $hostCopies; do
  [ -f "\$file" ] || continue
  sed -i -E $_entriesRewrite "\$file"
done
''')}',
  );
  await session.runScriptInContainer(container, '''
for hook in ${PatchEntrypoint.hooks}/*.sh; do
  [ -f "\$hook" ] || continue
  sh "\$hook" < /dev/null || echo "patch entrypoint: \$hook failed"
done
''', shell: 'sh');
  await session.run(
    'for hook in $hostHooks; do [ -f "\$hook" ] || continue; '
    '${PatchHostHooks.runHookCommand(r'"$hook"')} < /dev/null; done',
  );
}

final String legacyContainerMove =
    '''
legacy=$legacyVerqisDirectory
current=$verqisDirectory
moved=
for name in ${legacyContainerEntries.join(' ')}; do
  [ -e "\$legacy/\$name" ] || continue
  mkdir -p "\$current"
  if [ -e "\$current/\$name" ]; then
    rm -rf "\$legacy/\$name"
  else
    mv "\$legacy/\$name" "\$current/\$name"
  fi
  moved=1
done
wrapper=
if grep -qF '${PatchEntrypoint.legacyMarker}' ${PatchEntrypoint.script} 2>/dev/null; then
  wrapper=${PatchEntrypoint.script}
  moved=1
fi
[ -n "\$moved" ] || exit 0
for file in \$wrapper "\$current"/patches/*.sh "\$current"/access-limits/*.sh "\$current"/managed-rules/serve; do
  [ -f "\$file" ] || continue
  sed -i -E $_entriesRewrite \\
    -e 's/^${PatchEntrypoint.legacyMarker}\$/${PatchEntrypoint.markerName} 1/' "\$file"
done
echo $_layoutMoved
''';
