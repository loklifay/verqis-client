import 'dart:io';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/access_limit.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/json_read.dart';
import '../../ssh/ssh_session.dart';
import '../clients_table.dart';
import '../container_paths.dart';
import '../patch_entrypoint.dart';
import '../legacy_names.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';
import 'marked_access_limits.dart';
import 'peer_sweep.dart';
import 'pq_psk_ledger.dart';

/// [addresses] travel with the limit: `tc` keys on addresses, not peers.
typedef AccessLimitEntry = ({AccessLimit limit, List<String> addresses});

/// Keeps the last reading beside the total, since the interface counter resets
/// whenever the interface is raised.
typedef AccessUsage = ({
  int usedBytes,
  int lastSeenBytes,
  String periodMark,
  DateTime? periodStartedAt,
  DateTime? exhaustedAt,
});

/// Caps what an access carries and how fast. The volume is counted by a timed
/// sweep that comments exhausted peers out, the speed is a `tc` class per
/// access. Usage stays out of `clientsTable`, so the sweep does not race edits.
final class AccessLimitsPatch implements ServerPatch {
  const AccessLimitsPatch();

  static const String directory = '$verqisDirectory/access-limits';

  static const String limitsPath = '$directory/limits';

  static const String statePath = '$directory/state';
  static const String stampPath = '$directory/swept';

  /// The whole container's ceiling in kilobits, or `0`.
  static const String ceilingPath = '$directory/ceiling';

  static const String sweepPath = '$directory/sweep.sh';
  static const String ratePath = '$directory/rate.sh';

  static const String limitsKey = 'limits';
  static const String ceilingKey = 'ceiling';
  static const String quotaKey = 'quota';
  static const String periodKey = 'period';
  static const String rateKey = 'rate';
  static const String addressesKey = 'addresses';

  static const Duration tick = Duration(minutes: 5);

  /// Also run by the shaping half: a recreated container loses the package.
  static const String installTrafficControl =
      'command -v apk > /dev/null 2>&1 && '
      'apk add --no-cache iproute2 > /dev/null 2>&1';

  @override
  ServerPatchId get id => ServerPatchId.accessLimits;

  @override
  PatchControl get control => PatchControl.elsewhere;

  /// XRay is counted by socket mark ([MarkedAccessLimits]). Shadowsocks gets no
  /// mark, so it is not offered.
  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  static bool countsByMark(DockerContainer container) =>
      container == DockerContainer.xray;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final limits = decodeAccessLimits(context.settings);
    final ceiling = decodeContainerCeiling(context.settings);
    if (limits.isEmpty && ceiling == null) return const PatchPrecheck.ready();
    if (countsByMark(context.docker)) {
      return MarkedAccessLimits.precheck(context);
    }
    if (ceiling == null &&
        !limits.values.any((entry) => entry.limit.rateKbits != null)) {
      return const PatchPrecheck.ready();
    }

    final present = await _hasTrafficControl(context);
    if (present == null) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerUnreachable,
      );
    }
    if (present) return const PatchPrecheck.ready();

    if (!context.applying) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.trafficControlMissing,
      );
    }
    await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"$installTrafficControl" 2>/dev/null',
    );
    return await _hasTrafficControl(context) ?? false
        ? const PatchPrecheck.ready()
        : const PatchPrecheck.blocked(PatchFailureReason.trafficControlMissing);
  }

  /// Null when the container did not answer.
  Future<bool?> _hasTrafficControl(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"command -v tc > /dev/null && echo tc=1 || echo tc=0" 2>/dev/null',
    );
    if (!answer.stdout.contains('tc=')) return null;
    return answer.stdout.contains('tc=1');
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final limits = decodeAccessLimits(context.settings);
    final ceiling = decodeContainerCeiling(context.settings);
    if (countsByMark(context.docker)) {
      if (limits.isEmpty && ceiling == null) {
        await remove(context);
        return const PatchApplication();
      }
      return MarkedAccessLimits.apply(context, limits, ceiling);
    }
    if ((limits.isEmpty && ceiling == null) ||
        context.tunnelInterface.isEmpty) {
      await remove(context);
      return const PatchApplication();
    }

    final paths = containerPathsOf(context.docker);
    final container = context.containerName;
    await context.session.uploadTextToContainer(
      container,
      encodeLimits(limits),
      limitsPath,
    );
    // Written even when there is none, otherwise a stale ceiling stays.
    await context.session.uploadTextToContainer(
      container,
      '${ceiling ?? 0}\n',
      ceilingPath,
    );
    await context.session.uploadTextToContainer(
      container,
      _sweepScript(paths),
      sweepPath,
    );
    await context.session.uploadTextToContainer(
      container,
      _rateScript(paths),
      ratePath,
    );
    await context.session.run(
      'sudo docker exec -i $container chmod a+x $sweepPath $ratePath',
    );

    return PatchApplication(
      settings: encodeAccessLimits(limits, ceiling: ceiling),
      containerHook: _containerHook,
      hostHook: hostHookOf(container),
      hostSchedule: EveryMinutes(tick.inMinutes),
    );
  }

  /// Exhausted peers stay out. Only raising a limit restores one.
  @override
  Future<void> remove(ServerPatchContext context) async {
    if (countsByMark(context.docker)) {
      return MarkedAccessLimits.remove(context);
    }
    final container = context.containerName;
    final tunnel = context.tunnelInterface;
    final classes = tunnel.isEmpty
        ? ''
        : 'tc qdisc del dev $tunnel root 2>/dev/null; '
              'tc qdisc del dev $tunnel ingress 2>/dev/null; '
              'tc actions flush action police 2>/dev/null; ';

    await removeHostHook(
      session: context.session,
      container: container,
      id: id,
    );
    await context.session.run(
      'sudo docker exec -i $container sh -c '
      '"${classes}rm -rf $directory"',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    if (countsByMark(context.docker)) {
      return MarkedAccessLimits.probe(
        context,
        shapes: shapesTraffic(
          decodeAccessLimits(context.settings),
          decodeContainerCeiling(context.settings),
        ),
      );
    }
    final tunnel = context.tunnelInterface;
    final result = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"${testEitherPath('-f', PatchEntrypoint.hookPath(id))} '
      '&& echo hook=1 || echo hook=0; '
      'tc qdisc show dev $tunnel 2>/dev/null | grep -q htb '
      '&& echo shaped=1 || echo shaped=0" 2>/dev/null; '
      '${scheduledProbe(context.containerName, id)}',
    );
    if (!result.stdout.contains('hook=')) return ServerPatchState.unknown;

    final shapes = shapesTraffic(
      decodeAccessLimits(context.settings),
      decodeContainerCeiling(context.settings),
    );
    final on =
        result.stdout.contains('hook=1') &&
        result.stdout.contains('timer=1') &&
        (!shapes || result.stdout.contains('shaped=1'));
    return on ? ServerPatchState.applied : ServerPatchState.absent;
  }

  static const String _containerHook =
      '''
#!/bin/sh
# Written by the Verqis client: the access limits patch. The shaping goes on
# the interface that has just come up, and the counting catches up on it.

sh $ratePath
sh $sweepPath
''';

  /// Only counts: rebuilding the classes on a timer would reset shaping state.
  static String hostHookOf(String container) =>
      '''
#!/bin/sh
# Written by the Verqis client: the machine half of the access limits patch
# for $container.

container=$container

${waitForContainer(r'"$container"')}
docker exec -i "\$container" sh $sweepPath || exit 0
''';

  /// The clock of both sweeps: one reading of the time for every access. A
  /// tick that could not read it stops: an empty mark would open a new period
  /// and drop what every access used.
  static const String quotaClock = r'''
now=$(date -u +%s)
month=$(date -u +%Y%m)
day=$(date -u +%Y%m%d)
[ -n "$now" ] && [ -n "$month" ] && [ -n "$day" ] || exit 0
''';

  /// Opens one access of a sweep's loop over `limits`: its period, the line of
  /// `state` it left, and a fresh count where a new calendar period began. The
  /// line is written back as `client used last mark opened exhausted`.
  static const String quotaPeriodOf = r'''
  case "$period" in
    day) mark=$day ;;
    *) mark=$month ;;
  esac

  used=0; last=0; held=; opened=0; exhausted=0
  state=$(awk -v k="$client" '$1 == k { print; exit }' "$dir/state" \
    2>/dev/null)
  if [ -n "$state" ]; then
    set -- $state
    used=$2; last=$3; held=$4; opened=$5; exhausted=$6
  fi

  if [ "$held" != "$mark" ]; then
    # A new calendar period opened. The counter did not move, so only what was
    # added up starts again.
    used=0
    opened=$now
  fi
  [ "$opened" -gt 0 ] 2>/dev/null || opened=$now
''';

  /// A reading below the stored one means the interface restarted, and then
  /// the whole reading is the delta.
  static String _sweepScript(ContainerPaths paths) =>
      '''
#!/bin/sh
# Written by the Verqis client: the volume half of the access limits patch.
# Runs at every container start and on the timer of the machine.

dir=$directory
config=${paths.config}
interface=${paths.interface}
ledger=$pqPskLedgerPath

[ -f "\$dir/limits" ] || exit 0
[ -f "\$config" ] || exit 0

# Exact bytes. `show all` answers in human units, and a quota cannot be made of
# "1.05 MiB".
${paths.binary} show "\$interface" transfer > "\$dir/transfer.new" 2>/dev/null
if [ ! -s "\$dir/transfer.new" ]; then
  # The interface said nothing at all. Treating that as every counter having
  # been reset would add each of them again whole on the next tick, which is
  # the one defect of this feature nobody would ever see.
  rm -f "\$dir/transfer.new"
  exit 0
fi
mv "\$dir/transfer.new" "\$dir/transfer"

# A session on a post-quantum key runs on an ephemeral peer, and its bytes
# count under the access it stands in for.
if [ -s "\$ledger" ]; then
  fold=\$(cat <<'AWK'
$pqPskFoldProgram
AWK
)
  awk "\$fold" "\$ledger" "\$dir/transfer" > "\$dir/transfer.folded" \\
    && mv "\$dir/transfer.folded" "\$dir/transfer"
fi

${peerSweepFunctions(paths)}
${quotaClock}changed=0
: > "\$dir/state.new"
live_peers

while read -r client quota period rate addresses || [ -n "\$client" ]; do
  [ -n "\$client" ] || continue

$quotaPeriodOf
  seen=\$(awk -v k="\$client" '\$1 == k { print \$2 + \$3; exit }' \\
    "\$dir/transfer")
  if [ -n "\$seen" ]; then
    folded=\$(awk -v k="\$client" '\$1 == k { print \$4; exit }' "\$dir/transfer")
    if [ "\$seen" -lt "\$last" ] && [ "\$folded" = 1 ] \\
      && [ \$((last - seen)) -lt \$((last / 64 + 1048576)) ]; then
      # An ephemeral peer went with the bytes of its last moment, which an
      # earlier sweep already counted: not an interface raised again.
      :
    elif [ "\$seen" -lt "\$last" ]; then
      used=\$((used + seen))
    else
      used=\$((used + seen - last))
    fi
    last=\$seen
  else
    # Not on the interface: taken off, or raised again without it. Either way
    # its counter starts from zero.
    last=0
  fi

  # Whether the access is still let in, asked of the file that decides it.
  if is_live "\$client"; then live=1; else live=0; fi

  if [ "\$quota" -gt 0 ] && [ "\$used" -ge "\$quota" ]; then
    if [ "\$live" = 1 ] && shut_out "\$client"; then
      changed=1
      exhausted=\$now
    fi
  elif [ "\$live" = 1 ]; then
    # Under the limit and let in again: somebody raised it on purpose, and the
    # mark goes with the reason for it.
    exhausted=0
  fi

  echo "\$client \$used \$last \$mark \$opened \$exhausted" >> "\$dir/state.new"
done < "\$dir/limits"

mv "\$dir/state.new" "\$dir/state"
rm -f "\$dir/live"

[ "\$changed" = 1 ] && sync_peers

date -u +%s > "\$dir/swept"
''';

  /// Downstream is shaped under a root class holding the ceiling. Upstream is
  /// policed with one shared policer by index, so accesses share the ceiling.
  static String _rateScript(ContainerPaths paths) =>
      '''
#!/bin/sh
# Written by the Verqis client: the speed half of the access limits patch.
# Runs when the interface comes up and when the limits change.

dir=$directory
interface=${paths.interface}

ceiling=\$(cat "\$dir/ceiling" 2>/dev/null)
case "\$ceiling" in
  ''|*[!0-9]*) ceiling=0 ;;
esac

# A container made again comes back off the image, without the package the
# shaping needs and without the classes. Asked for only when there is something
# to shape: a container that merely counts never needs tc at all.
if ! command -v tc > /dev/null 2>&1; then
  shapes=0
  [ "\$ceiling" -gt 0 ] && shapes=1
  [ "\$shapes" = 0 ] && [ -s "\$dir/limits" ] \\
    && awk '\$4 + 0 > 0 { found = 1 } END { exit !found }' "\$dir/limits" \\
    && shapes=1
  [ "\$shapes" = 1 ] || exit 0
  $installTrafficControl
  command -v tc > /dev/null 2>&1 || exit 0
fi

# Torn down whole and built again: a tree built from nothing is the same tree
# every time, which is what makes applying twice the same as applying once.
tc qdisc del dev "\$interface" root 2>/dev/null
tc qdisc del dev "\$interface" ingress 2>/dev/null
tc actions flush action police 2>/dev/null

[ -s "\$dir/limits" ] || [ "\$ceiling" -gt 0 ] || exit 0

# Two hundred milliseconds of the rate, and never less than a handful of
# packets: a burst below that stalls every connection going through it.
burst_of() {
  value=\$((\$1 * 25))
  [ "\$value" -lt 15000 ] && value=15000
  echo "\$value"
}

if [ "\$ceiling" -gt 0 ]; then
  total="\${ceiling}kbit"
else
  total=10gbit
fi

tc qdisc add dev "\$interface" root handle 1: htb default 2 || exit 0
tc class add dev "\$interface" parent 1: classid 1:1 htb \\
  rate \$total ceil \$total
tc class add dev "\$interface" parent 1:1 classid 1:2 htb \\
  rate \$total ceil \$total
tc qdisc add dev "\$interface" ingress handle ffff: 2>/dev/null

if [ "\$ceiling" -gt 0 ]; then
  tc actions add action police rate "\${ceiling}kbit" \\
    burst "\$(burst_of "\$ceiling")" conform-exceed drop index 1 2>/dev/null
fi

class=10

if [ -s "\$dir/limits" ]; then
  while read -r client quota period rate addresses || [ -n "\$client" ]; do
    [ -n "\$rate" ] || continue
    [ "\$rate" -gt 0 ] 2>/dev/null || continue
    [ -n "\$addresses" ] || continue

    burst=\$(burst_of "\$rate")
    if [ "\$ceiling" -gt 0 ]; then
      up="action police rate \${rate}kbit burst \$burst conform-exceed pipe \\
action police index 1"
    else
      up="action police rate \${rate}kbit burst \$burst conform-exceed drop"
    fi

    tc class add dev "\$interface" parent 1:1 classid 1:\$class htb \\
      rate \${rate}kbit ceil \${rate}kbit

    for address in \$addresses; do
      case "\$address" in
        *:*)
          tc filter add dev "\$interface" protocol ipv6 parent 1: prio 2 u32 \\
            match ip6 dst "\$address"/128 flowid 1:\$class
          tc filter add dev "\$interface" protocol ipv6 parent ffff: prio 2 \\
            u32 match ip6 src "\$address"/128 \$up
          ;;
        *)
          tc filter add dev "\$interface" protocol ip parent 1: prio 1 u32 \\
            match ip dst "\$address"/32 flowid 1:\$class
          tc filter add dev "\$interface" protocol ip parent ffff: prio 1 u32 \\
            match ip src "\$address"/32 \$up
          ;;
      esac
    done
    class=\$((class + 1))
  done < "\$dir/limits"
fi

# Whatever nobody named goes to the default class on the way down and to the
# shared policer on the way up.
if [ "\$ceiling" -gt 0 ]; then
  tc filter add dev "\$interface" protocol all parent ffff: prio 9 u32 \\
    match u32 0 0 action police index 1
fi
''';
}

/// Sorted, so equal input writes an equal file. Zero means no limit. The last
/// line needs its newline too, or `while read` skips it.
String encodeLimits(Map<String, AccessLimitEntry> limits) {
  final ids = limits.keys.toList()..sort();
  return [
    for (final id in ids)
      if (limits[id] case final AccessLimitEntry entry)
        [
          id,
          entry.limit.quotaBytes ?? 0,
          entry.limit.period.wireName,
          entry.limit.rateKbits ?? 0,
          ...entry.addresses,
        ].join(' '),
    '',
  ].join('\n');
}

Map<String, AccessLimitEntry> parseLimits(String text) {
  final limits = <String, AccessLimitEntry>{};
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 4 || !isClientId(parts.first)) continue;
    final quota = int.tryParse(parts[1]);
    final rate = int.tryParse(parts[3]);
    if (quota == null || rate == null) continue;
    limits[parts.first] = (
      limit: AccessLimit(
        quotaBytes: quota > 0 ? quota : null,
        period: QuotaPeriod.fromWireName(parts[2]) ?? QuotaPeriod.month,
        rateKbits: rate > 0 ? rate : null,
      ),
      addresses: [
        for (final address in parts.skip(4))
          if (InternetAddress.tryParse(address) != null) address,
      ],
    );
  }
  return limits;
}

Map<String, AccessUsage> parseAccessUsage(String text) {
  final usage = <String, AccessUsage>{};
  for (final line in text.split('\n')) {
    final parts = line.trim().split(RegExp(r'\s+'));
    if (parts.length < 6 || !isClientId(parts.first)) continue;
    final used = int.tryParse(parts[1]);
    final seen = int.tryParse(parts[2]);
    if (used == null || seen == null) continue;
    usage[parts.first] = (
      usedBytes: used,
      lastSeenBytes: seen,
      periodMark: parts[3],
      periodStartedAt: _at(parts[4]),
      exhaustedAt: _at(parts[5]),
    );
  }
  return usage;
}

DateTime? _parseLimitsSweptAt(String stamp) => _at(stamp.trim());

int? _parseCeiling(String text) {
  final kbits = int.tryParse(text.trim());
  return kbits == null || kbits <= 0 ? null : kbits;
}

/// The shell writes zero for «never».
DateTime? _at(String value) {
  final seconds = int.tryParse(value);
  return seconds == null || seconds <= 0
      ? null
      : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
}

typedef AccessLimitsStatus = ({
  DateTime? sweptAt,
  Map<String, AccessUsage> usage,
  Map<String, AccessLimitEntry> known,
  int? ceiling,
});

const AccessLimitsStatus emptyAccessLimitsStatus = (
  sweptAt: null,
  usage: <String, AccessUsage>{},
  known: <String, AccessLimitEntry>{},
  ceiling: null,
);

Future<AccessLimitsStatus> readAccessLimits({
  required SshSession session,
  required DockerContainer container,
}) async {
  final stamp = await session.readTextFromContainer(
    container.wireName,
    AccessLimitsPatch.stampPath,
  );
  final state = await session.readTextFromContainer(
    container.wireName,
    AccessLimitsPatch.statePath,
  );
  final limits = await session.readTextFromContainer(
    container.wireName,
    AccessLimitsPatch.limitsPath,
  );
  final ceiling = await session.readTextFromContainer(
    container.wireName,
    AccessLimitsPatch.ceilingPath,
  );
  return (
    sweptAt: _parseLimitsSweptAt(stamp),
    usage: parseAccessUsage(state),
    known: parseLimits(limits),
    ceiling: _parseCeiling(ceiling),
  );
}

/// Drops anything that is not an id or an address: both reach a shell.
Map<String, AccessLimitEntry> decodeAccessLimits(
  Map<String, Object?> settings,
) {
  final stored = readObject(settings, AccessLimitsPatch.limitsKey);
  final limits = <String, AccessLimitEntry>{};

  for (final entry in stored.entries) {
    if (!isClientId(entry.key)) continue;
    if (entry.value is! Map<String, Object?>) continue;
    final value = entry.value! as Map<String, Object?>;

    final quota = readInt(value, AccessLimitsPatch.quotaKey);
    final rate = readInt(value, AccessLimitsPatch.rateKey);
    if ((quota == null || quota <= 0) && (rate == null || rate <= 0)) continue;

    limits[entry.key] = (
      limit: AccessLimit(
        quotaBytes: quota != null && quota > 0 ? quota : null,
        period:
            QuotaPeriod.fromWireName(
              readString(value, AccessLimitsPatch.periodKey) ?? '',
            ) ??
            QuotaPeriod.month,
        rateKbits: rate != null && rate > 0 ? rate : null,
      ),
      addresses: [
        for (final address in readStringList(
          value,
          AccessLimitsPatch.addressesKey,
        ))
          if (InternetAddress.tryParse(address) != null) address,
      ],
    );
  }
  return limits;
}

int? decodeContainerCeiling(Map<String, Object?> settings) {
  final kbits = readInt(settings, AccessLimitsPatch.ceilingKey);
  return kbits == null || kbits <= 0 ? null : kbits;
}

Map<String, Object?> encodeAccessLimits(
  Map<String, AccessLimitEntry> limits, {
  int? ceiling,
}) => {
  if (ceiling != null && ceiling > 0) AccessLimitsPatch.ceilingKey: ceiling,
  AccessLimitsPatch.limitsKey: <String, Object?>{
    for (final entry in limits.entries)
      if (isClientId(entry.key) && !entry.value.limit.isEmpty)
        entry.key: <String, Object?>{
          if (entry.value.limit.quotaBytes case final int quota)
            AccessLimitsPatch.quotaKey: quota,
          AccessLimitsPatch.periodKey: entry.value.limit.period.wireName,
          if (entry.value.limit.rateKbits case final int rate)
            AccessLimitsPatch.rateKey: rate,
          AccessLimitsPatch.addressesKey: [
            for (final address in entry.value.addresses)
              if (InternetAddress.tryParse(address) != null) address,
          ],
        },
  },
};
