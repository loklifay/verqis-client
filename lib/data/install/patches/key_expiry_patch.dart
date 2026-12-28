import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/json_read.dart';
import '../../ssh/server_clock.dart';
import '../../ssh/ssh_session.dart';
import '../clients_table.dart';
import '../container_paths.dart';
import '../patch_entrypoint.dart';
import '../legacy_names.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';
import 'peer_sweep.dart';

/// Revokes accesses by the server's own clock, on a schedule and at every
/// container start. The sweep reads a plain `<epoch> <clientId>` list, as the
/// Alpine container has nothing to parse JSON with.
final class KeyExpiryPatch implements ServerPatch {
  const KeyExpiryPatch();

  static const String directory = '$verqisDirectory/key-expiry';
  static const String schedulePath = '$directory/schedule';
  static const String stampPath = '$directory/swept';

  /// The container asks the machine for a restart through this file.
  static const String restartPath = '$directory/restart';

  static const String deadlinesKey = 'deadlines';
  static const String hourKey = 'hour';

  /// Night: the XRay sweep restarts the container for everybody.
  static const int defaultSweepHour = 4;

  static const Duration tick = Duration(minutes: 5);

  @override
  ServerPatchId get id => ServerPatchId.keyExpiry;

  @override
  PatchControl get control => PatchControl.elsewhere;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (decodeKeyExpiryDeadlines(context.settings).isEmpty) {
      return const PatchPrecheck.ready();
    }
    return _sweepsByRestart(context.docker)
        ? const PatchPrecheck.ready(notices: {PatchNotice.restartOnExpiry})
        : const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final deadlines = decodeKeyExpiryDeadlines(context.settings);
    final hour = decodeKeyExpiryHour(context.settings);
    if (deadlines.isEmpty) {
      await remove(context);
      return const PatchApplication();
    }

    await context.session.uploadTextToContainer(
      context.containerName,
      encodeSchedule(deadlines),
      schedulePath,
    );

    return PatchApplication(
      settings: encodeKeyExpiry(deadlines, hour: hour),
      containerHook: _containerHook(context),
      hostHook: _hostHook(context),
      hostSchedule: _sweepsByRestart(context.docker)
          ? DailyAt(hour)
          : EveryMinutes(tick.inMinutes),
    );
  }

  /// Already expired peers stay out. Only extending a deadline restores one.
  @override
  Future<void> remove(ServerPatchContext context) async {
    await removeHostHook(
      session: context.session,
      container: context.containerName,
      id: id,
    );
    await context.session.run(
      'sudo docker exec -i ${context.containerName} rm -rf $directory',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final result = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"${testEitherPath('-f', PatchEntrypoint.hookPath(id))} '
      '&& echo hook=1 || echo hook=0" '
      '2>/dev/null; '
      '${scheduledProbe(context.containerName, id)}',
    );
    if (!result.stdout.contains('hook=')) return ServerPatchState.unknown;

    return result.stdout.contains('hook=1') && result.stdout.contains('timer=1')
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  static bool _sweepsByRestart(DockerContainer container) =>
      container.protocol == VpnProtocol.xray ||
      container.protocol == VpnProtocol.ssXray;

  static String _hostHook(ServerPatchContext context) {
    final container = context.containerName;
    final restart = _sweepsByRestart(context.docker)
        ? '''

if docker exec -i "\$container" test -f $restartPath; then
  docker exec -i "\$container" rm -f $restartPath
  docker restart "\$container" > /dev/null
fi
'''
        : '';

    return '''
#!/bin/sh
# Written by the Verqis client: the machine half of the key expiry patch
# for $container.

container=$container

${waitForContainer(r'"$container"')}
docker exec -i "\$container" sh $_hookInContainer || exit 0
$restart''';
  }

  static String _containerHook(ServerPatchContext context) =>
      _sweepsByRestart(context.docker)
      ? _xraySweep()
      : _wireGuardSweep(containerPathsOf(context.docker));

  /// Edits the file and syncs the interface: either alone lets the peer back.
  static String _wireGuardSweep(ContainerPaths paths) =>
      '''
#!/bin/sh
# Written by the Verqis client: the key expiry patch. Runs at every container
# start and on the timer of the machine.

dir=$directory
config=${paths.config}
interface=${paths.interface}

[ -f "\$dir/schedule" ] || exit 0
[ -f "\$config" ] || exit 0

${peerSweepFunctions(paths)}
now=\$(date -u +%s)
changed=0
live_peers

while read -r deadline client || [ -n "\$client" ]; do
  [ -n "\$client" ] || continue
  [ "\$now" -ge "\$deadline" ] 2>/dev/null || continue

  is_live "\$client" || continue
  shut_out "\$client" && changed=1
done < "\$dir/schedule"
rm -f "\$dir/live"

[ "\$changed" = 1 ] && sync_peers

date -u +%s > "\$dir/swept"
''';

  /// The awk edit is verified before use: still a server config, exactly one
  /// object fewer and the id gone, otherwise a mangled file kills the server.
  static String _xraySweep() =>
      '''
#!/bin/sh
# Written by the Verqis client: the key expiry patch. Runs at every container
# start and on the timer of the machine.

dir=$directory
config=${xrayContainerPaths.config}

[ -f "\$dir/schedule" ] || exit 0
[ -f "\$config" ] || exit 0

program=\$(cat <<'AWK'
$_dropXrayClientProgram
AWK
)

braces() {
  tr -cd "\$2" < "\$1" | wc -c | tr -d ' '
}

now=\$(date -u +%s)
changed=0

while read -r deadline client || [ -n "\$client" ]; do
  [ -n "\$client" ] || continue
  [ "\$now" -ge "\$deadline" ] 2>/dev/null || continue
  grep -qF "\$client" "\$config" || continue

  awk -v id="\$client" "\$program" "\$config" > "\$config.sweeping" || continue

  if [ -s "\$config.sweeping" ] \\
    && grep -q '"inbounds"' "\$config.sweeping" \\
    && ! grep -qF "\$client" "\$config.sweeping" \\
    && [ "\$(braces "\$config.sweeping" '{')" \\
      -eq "\$((\$(braces "\$config" '{') - 1))" ] \\
    && [ "\$(braces "\$config.sweeping" '}')" \\
      -eq "\$((\$(braces "\$config" '}') - 1))" ]; then
    cp "\$config" "\$config.bak"
    mv "\$config.sweeping" "\$config"
    changed=1
  else
    rm -f "\$config.sweeping"
  fi
done < "\$dir/schedule"

[ "\$changed" = 1 ] && touch $restartPath

date -u +%s > "\$dir/swept"
exit 0
''';
}

final String _hookInContainer = PatchEntrypoint.hookPath(
  ServerPatchId.keyExpiry,
);

/// A client is a flat object, so its bounds are the nearest braces around the
/// id. Anything nested between them leaves the document alone.
const String _dropXrayClientProgram = r'''
{ doc = doc $0 "\n" }
END {
  pos = index(doc, id)
  if (pos == 0) { printf "%s", doc; exit 1 }

  start = pos
  while (start > 1 && substr(doc, start, 1) != "{") start--
  stop = pos
  while (stop <= length(doc) && substr(doc, stop, 1) != "}") stop++
  if (substr(doc, start, 1) != "{" || substr(doc, stop, 1) != "}") {
    printf "%s", doc; exit 1
  }

  body = substr(doc, start + 1, stop - start - 1)
  if (index(body, "{") > 0 || index(body, "}") > 0) { printf "%s", doc; exit 1 }

  left = substr(doc, 1, start - 1)
  right = substr(doc, stop + 1)
  if (match(right, /^[ \t\r\n]*,/)) right = substr(right, RLENGTH + 1)
  else if (match(left, /,[ \t\r\n]*$/)) left = substr(left, 1, RSTART - 1)
  printf "%s%s", left, right
}
''';

/// Sorted, so equal input writes an equal file. The last line needs its
/// newline too, otherwise `while read` skips it.
String encodeSchedule(Map<String, DateTime> deadlines) {
  final ids = deadlines.keys.toList()..sort();
  return [
    for (final id in ids)
      '${deadlines[id]!.toUtc().millisecondsSinceEpoch ~/ 1000} $id',
    '',
  ].join('\n');
}

Map<String, DateTime> parseSchedule(String text) {
  final deadlines = <String, DateTime>{};
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length != 2) continue;
    final seconds = int.tryParse(parts.first);
    if (seconds == null || !isClientId(parts.last)) continue;
    deadlines[parts.last] = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    );
  }
  return deadlines;
}

DateTime? _parseSweptAt(String stamp) {
  final seconds = int.tryParse(stamp.trim());
  return seconds == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
}

/// [clockSkew] is how far the server's clock, which the sweep goes by, runs
/// ahead of this device's.
typedef KeyExpiryStatus = ({
  DateTime? sweptAt,
  Map<String, DateTime> scheduled,
  Duration? clockSkew,
});

const KeyExpiryStatus emptyKeyExpiryStatus = (
  sweptAt: null,
  scheduled: <String, DateTime>{},
  clockSkew: null,
);

Future<KeyExpiryStatus> readKeyExpiry({
  required SshSession session,
  required DockerContainer container,
  DateTime Function() now = DateTime.now,
}) async {
  final stamp = await session.readTextFromContainer(
    container.wireName,
    KeyExpiryPatch.stampPath,
  );
  final schedule = await session.readTextFromContainer(
    container.wireName,
    KeyExpiryPatch.schedulePath,
  );
  return (
    sweptAt: _parseSweptAt(stamp),
    scheduled: parseSchedule(schedule),
    clockSkew: await readServerClockSkew(session, now: now),
  );
}

/// Drops anything that is not a client id: it ends up in a file a shell reads.
Map<String, DateTime> decodeKeyExpiryDeadlines(Map<String, Object?> settings) {
  final stored = readObject(settings, KeyExpiryPatch.deadlinesKey);
  return {
    for (final entry in stored.entries)
      if (isClientId(entry.key))
        if (entry.value case final String at)
          if (DateTime.tryParse(at) case final DateTime deadline)
            entry.key: deadline.toUtc(),
  };
}

int decodeKeyExpiryHour(Map<String, Object?> settings) =>
    (readInt(settings, KeyExpiryPatch.hourKey) ??
            KeyExpiryPatch.defaultSweepHour)
        .clamp(0, 23);

Map<String, Object?> encodeKeyExpiry(
  Map<String, DateTime> deadlines, {
  int hour = KeyExpiryPatch.defaultSweepHour,
}) => {
  KeyExpiryPatch.deadlinesKey: <String, Object?>{
    for (final entry in deadlines.entries)
      if (isClientId(entry.key))
        entry.key: entry.value.toUtc().toIso8601String(),
  },
  KeyExpiryPatch.hourKey: hour.clamp(0, 23),
};
