import '../../../core/errors.dart';
import '../../../domain/server/server_patch.dart';
import '../../ssh/ssh_session.dart';
import '../clients_table.dart';
import '../container_paths.dart';
import '../patch_entrypoint.dart';
import '../legacy_names.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';
import '../xray_server_apply.dart';
import 'access_limits_patch.dart';

/// Access limits for XRay, keyed on the mark each VLESS access's own
/// `freedom` outbound puts on its sockets. Directions are reversed from
/// WireGuard: upstream is queued, downstream is policed.
abstract final class MarkedAccessLimits {
  static const String _directory = AccessLimitsPatch.directory;

  static const String releasePath = '$_directory/release';

  /// So removal takes away only what this patch installed.
  static const String _packagesPath = '$_directory/packages';

  static String get _config => xrayContainerPaths.config;

  static Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final answer = await _inContainer(context, _toolsProbe);
    if (!answer.contains('tools=')) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerUnreachable,
      );
    }
    if (answer.contains('tools=1')) return const PatchPrecheck.ready();

    if (!context.applying) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.markCountingToolsMissing,
      );
    }

    await _inContainer(context, _installTools);
    final countable = await _inContainer(context, _countingProbe);
    if (!countable.contains('countable=1')) {
      await remove(context);
      return const PatchPrecheck.blocked(
        PatchFailureReason.markCountingUnavailable,
      );
    }
    return const PatchPrecheck.ready();
  }

  /// Whether turning the first limit on restarts the container: only a
  /// document written before the marks were routed needs it.
  static Future<bool> restarts({
    required SshSession session,
    required String container,
  }) async => !xrayRoutesUserMarks(
    await session.readTextFromContainer(container, _config),
  );

  static Future<PatchApplication> apply(
    ServerPatchContext context,
    Map<String, AccessLimitEntry> limits,
    int? ceiling,
  ) async {
    final session = context.session;
    final container = context.containerName;

    await session.uploadTextToContainer(
      container,
      encodeLimits(limits),
      AccessLimitsPatch.limitsPath,
    );
    await session.uploadTextToContainer(
      container,
      '${ceiling ?? 0}\n',
      AccessLimitsPatch.ceilingPath,
    );
    await session.uploadTextToContainer(
      container,
      _sweepScript(),
      AccessLimitsPatch.sweepPath,
    );
    await session.uploadTextToContainer(
      container,
      _rateScript(),
      AccessLimitsPatch.ratePath,
    );
    await session.run(
      'sudo docker exec -i $container chmod a+x '
      '${AccessLimitsPatch.sweepPath} ${AccessLimitsPatch.ratePath}',
    );
    await _inContainer(context, _forkRetired);

    final document = await session.readTextFromContainer(container, _config);
    if (!xrayRoutesUserMarks(document)) {
      await applyXrayServerConfig(session, context.docker, document);
    }

    return PatchApplication(
      settings: encodeAccessLimits(limits, ceiling: ceiling),
      containerHook: _containerHook,
      hostHook: AccessLimitsPatch.hostHookOf(container),
      hostSchedule: EveryMinutes(AccessLimitsPatch.tick.inMinutes),
    );
  }

  /// The marks and their outbounds stay: without the rules they count
  /// nothing.
  static Future<void> remove(ServerPatchContext context) async {
    await removeHostHook(
      session: context.session,
      container: context.containerName,
      id: ServerPatchId.accessLimits,
    );
    await _inContainer(context, _removeScript);
  }

  static Future<ServerPatchState> probe(
    ServerPatchContext context, {
    required bool shapes,
  }) async {
    final result = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_appliedProbe)} 2>/dev/null; '
      '${scheduledProbe(context.containerName, ServerPatchId.accessLimits)}',
    );
    if (!result.stdout.contains('hook=')) return ServerPatchState.unknown;

    final on =
        result.stdout.contains('hook=1') &&
        result.stdout.contains('timer=1') &&
        result.stdout.contains('counted=1') &&
        (!shapes || result.stdout.contains('shaped=1'));
    return on ? ServerPatchState.applied : ServerPatchState.absent;
  }

  /// Lets an exhausted access back in on the next sweep.
  static Future<void> release({
    required SshSession session,
    required String container,
    required String clientId,
  }) async {
    if (!isClientId(clientId)) return;
    await session.uploadTextToContainer(
      container,
      '$clientId\n',
      releasePath,
      append: true,
    );
  }

  static Future<String> _inContainer(
    ServerPatchContext context,
    String script,
  ) async => (await context.session.run(
    'sudo docker exec -i ${context.containerName} sh -c '
    '${quoteForShell(script)} 2>/dev/null',
  )).stdout;

  static const String _toolsProbe = '''
command -v tc > /dev/null 2>&1 && command -v iptables > /dev/null 2>&1 \\
  && echo tools=1 || echo tools=0
''';

  static const String _installTools =
      '''
mkdir -p $_directory
added=
command -v tc > /dev/null 2>&1 || added="\$added iproute2"
command -v iptables > /dev/null 2>&1 || added="\$added iptables"
if [ -n "\$added" ] && apk add --no-cache \$added > /dev/null 2>&1; then
  echo \$added >> $_packagesPath
fi
''';

  /// Writes throwaway rules: the question is whether the kernel takes them.
  static const String _countingProbe = '''
command -v tc > /dev/null 2>&1 || exit 0
command -v iptables > /dev/null 2>&1 || exit 0
ok=1
iptables -t mangle -N AMN_PROBE 2>/dev/null
iptables -t mangle -A AMN_PROBE -m mark ! --mark 0 -j CONNMARK --save-mark \\
  2>/dev/null || ok=0
iptables -t mangle -A AMN_PROBE -m connmark --mark 1000000000 \\
  -m comment --comment probe 2>/dev/null || ok=0
iptables -t mangle -F AMN_PROBE 2>/dev/null
iptables -t mangle -X AMN_PROBE 2>/dev/null
tc qdisc add dev lo ingress 2>/dev/null
tc filter add dev lo parent ffff: protocol all prio 1 u32 match u32 0 0 \\
  action connmark continue 2>/dev/null || ok=0
tc filter add dev lo parent ffff: protocol all prio 2 handle 1000000000 fw \\
  action police rate 1mbit burst 15000 conform-exceed drop 2>/dev/null || ok=0
tc qdisc del dev lo ingress 2>/dev/null
[ "\$ok" = 1 ] && echo countable=1
''';

  /// Puts the image's core back over the Amnezia fork a server may carry. The
  /// running fork marks alike until the next restart.
  static const String _forkRetired =
      '''
if [ -f /usr/bin/xray.orig ]; then
  cp -p /usr/bin/xray.orig /usr/bin/xray.new && mv /usr/bin/xray.new /usr/bin/xray \\
    && rm -f /usr/bin/xray.orig
fi
rm -f $_directory/core $_directory/restart
''';

  static const String _removeScript =
      '''
$_teardown
$_forkRetired
if [ -s $_packagesPath ]; then
  apk del \$(cat $_packagesPath) > /dev/null 2>&1
fi
rm -rf $_directory
''';

  static String get _appliedProbe =>
      '''
${testEitherPath('-f', PatchEntrypoint.hookPath(ServerPatchId.accessLimits))} \\
  && echo hook=1 || echo hook=0
iptables -S AMN_LIMITS_OUT > /dev/null 2>&1 && echo counted=1 || echo counted=0
$_findInterface
tc qdisc show dev "\$interface" 2>/dev/null | grep -q htb \\
  && echo shaped=1 || echo shaped=0
''';

  /// Found by the default route: Docker names it, and the resolver's network
  /// adds another.
  static const String _findInterface = r'''
interface=$(ip route show default 2>/dev/null \
  | awk '{ for (i = 1; i < NF; i++) if ($i == "dev") { print $(i + 1); exit } }')
''';

  static const String _teardown =
      '''
$_findInterface
if [ -n "\$interface" ] && command -v tc > /dev/null 2>&1; then
  tc qdisc del dev "\$interface" root 2>/dev/null
  tc qdisc del dev "\$interface" ingress 2>/dev/null
  tc actions flush action police 2>/dev/null
fi
if command -v iptables > /dev/null 2>&1; then
  while iptables -D OUTPUT -j AMN_LIMITS_OUT 2>/dev/null; do :; done
  while iptables -D INPUT -j AMN_LIMITS_IN 2>/dev/null; do :; done
  while iptables -t mangle -D OUTPUT -m mark ! --mark 0 \\
    -j CONNMARK --save-mark 2>/dev/null; do :; done
  for chain in AMN_LIMITS_OUT AMN_LIMITS_IN AMN_HOLD_OUT AMN_HOLD_IN; do
    iptables -F "\$chain" 2>/dev/null
    iptables -X "\$chain" 2>/dev/null
  done
fi
''';

  /// Counts before relaying the rules, which resets the counters, and again
  /// after, to hold whoever has run out.
  static const String _containerHook =
      '''
#!/bin/sh
# Written by the Verqis client: the access limits patch for XRay.

[ -f ${AccessLimitsPatch.sweepPath} ] || exit 0
sh ${AccessLimitsPatch.sweepPath}
sh ${AccessLimitsPatch.ratePath}
sh ${AccessLimitsPatch.sweepPath}
''';

  static String _rateScript() =>
      '''
#!/bin/sh
# Written by the Verqis client: the rules of the access limits patch for XRay.
# Runs at every container start and when the limits change.

dir=${AccessLimitsPatch.directory}
config=$_config

command -v tc > /dev/null 2>&1 || exit 0
command -v iptables > /dev/null 2>&1 || exit 0

ceiling=\$(cat "\$dir/ceiling" 2>/dev/null)
case "\$ceiling" in
  ''|*[!0-9]*) ceiling=0 ;;
esac

program=\$(cat <<'AWK'
$_markOfProgram
AWK
)

# Torn down whole and built again, which is what makes applying twice the same
# as applying once.
$_teardown

[ -s "\$dir/limits" ] || [ "\$ceiling" -gt 0 ] || exit 0
[ -n "\$interface" ] || exit 0

# The mark belongs to the socket, and a reply carries none. Saved on the
# connection on the way out, it is there for the reply on the way in.
iptables -t mangle -A OUTPUT -m mark ! --mark 0 -j CONNMARK --save-mark
for chain in AMN_HOLD_OUT AMN_HOLD_IN AMN_LIMITS_OUT AMN_LIMITS_IN; do
  iptables -N "\$chain"
done
iptables -A AMN_LIMITS_OUT -j AMN_HOLD_OUT
iptables -A AMN_LIMITS_IN -j AMN_HOLD_IN
iptables -I OUTPUT 1 -j AMN_LIMITS_OUT
iptables -I INPUT 1 -j AMN_LIMITS_IN

# Two hundred milliseconds of the rate, and never less than a handful of
# packets: a burst below that stalls every connection going through it.
burst_of() {
  value=\$((\$1 * 25))
  [ "\$value" -lt 15000 ] && value=15000
  echo "\$value"
}

shapes=0
[ "\$ceiling" -gt 0 ] && shapes=1
awk '\$4 + 0 > 0 { found = 1 } END { exit !found }' "\$dir/limits" \\
  2>/dev/null && shapes=1

if [ "\$shapes" = 1 ]; then
  if [ "\$ceiling" -gt 0 ]; then
    total="\${ceiling}kbit"
  else
    total=10gbit
  fi
  tc qdisc add dev "\$interface" root handle 1: htb default 2 || shapes=0
fi

if [ "\$shapes" = 1 ]; then
  tc class add dev "\$interface" parent 1: classid 1:1 htb \\
    rate \$total ceil \$total
  tc class add dev "\$interface" parent 1:1 classid 1:2 htb \\
    rate \$total ceil \$total
  tc qdisc add dev "\$interface" ingress handle ffff: 2>/dev/null
  # The mark of a reply lives on its connection until this hands it to the
  # packet, before any filter below asks for it.
  tc filter add dev "\$interface" parent ffff: protocol all prio 1 u32 \\
    match u32 0 0 action connmark continue
  if [ "\$ceiling" -gt 0 ]; then
    tc actions add action police rate "\${ceiling}kbit" \\
      burst "\$(burst_of "\$ceiling")" conform-exceed drop index 1 2>/dev/null
  fi
fi

class=10
while read -r client quota period rate rest || [ -n "\$client" ]; do
  [ -n "\$client" ] || continue
  fwmark=\$(awk -v id="\$client" "\$program" "\$config" 2>/dev/null)
  [ -n "\$fwmark" ] || continue

  # Only replies count on the way in: a connection over loopback, such as the
  # hop to WARP, crosses INPUT with what it sends as well.
  iptables -A AMN_LIMITS_OUT -m mark --mark "\$fwmark" \\
    -m comment --comment "\$client"
  iptables -A AMN_LIMITS_IN -m connmark --mark "\$fwmark" \\
    -m comment --comment "\$client" -m conntrack --ctdir REPLY

  [ "\$shapes" = 1 ] || continue
  [ "\$rate" -gt 0 ] 2>/dev/null || continue

  burst=\$(burst_of "\$rate")
  if [ "\$ceiling" -gt 0 ]; then
    down="action police rate \${rate}kbit burst \$burst conform-exceed pipe \\
action police index 1"
  else
    down="action police rate \${rate}kbit burst \$burst conform-exceed drop"
  fi

  tc class add dev "\$interface" parent 1:1 classid 1:\$class htb \\
    rate \${rate}kbit ceil \${rate}kbit
  tc filter add dev "\$interface" parent 1: protocol all prio 2 \\
    handle "\$fwmark" fw flowid 1:\$class
  tc filter add dev "\$interface" parent ffff: protocol all prio 2 \\
    handle "\$fwmark" fw \$down
  class=\$((class + 1))
done < "\$dir/limits"

# Whatever nobody named goes to the default class on the way out and to the
# shared policer on the way in.
if [ "\$shapes" = 1 ] && [ "\$ceiling" -gt 0 ]; then
  tc filter add dev "\$interface" protocol all parent ffff: prio 9 u32 \\
    match u32 0 0 action police index 1
fi
''';

  /// A reading below the stored one means the rules were relaid. An exhausted
  /// access stays held into the next period until the app releases it.
  static String _sweepScript() =>
      '''
#!/bin/sh
# Written by the Verqis client: the volume half of the access limits patch
# for XRay. Runs at every container start and on the timer of the machine.

dir=${AccessLimitsPatch.directory}
config=$_config

[ -f "\$dir/limits" ] || exit 0
command -v iptables-save > /dev/null 2>&1 || exit 0

iptables-save -c -t filter 2>/dev/null | awk '
$_countersProgram
' > "\$dir/transfer.new"
if [ ! -s "\$dir/transfer.new" ]; then
  # No counting rules at all: the container has just come up and the other
  # half has not laid them yet. Reading that as every counter reset would add
  # each of them again whole on the next tick.
  rm -f "\$dir/transfer.new"
  exit 0
fi
mv "\$dir/transfer.new" "\$dir/transfer"

program=\$(cat <<'AWK'
$_markOfProgram
AWK
)

${AccessLimitsPatch.quotaClock}: > "\$dir/state.new"
: > "\$dir/held.new"

while read -r client quota period rate rest || [ -n "\$client" ]; do
  [ -n "\$client" ] || continue

${AccessLimitsPatch.quotaPeriodOf}
  seen=\$(awk -v k="\$client" '\$1 == k { print \$2; exit }' "\$dir/transfer")
  if [ -n "\$seen" ]; then
    if [ "\$seen" -lt "\$last" ]; then
      used=\$((used + seen))
    else
      used=\$((used + seen - last))
    fi
    last=\$seen
  else
    last=0
  fi

  grep -qxF "\$client" "\$dir/release" 2>/dev/null && exhausted=0

  if [ "\$quota" -gt 0 ] && [ "\$used" -ge "\$quota" ]; then
    [ "\$exhausted" -gt 0 ] 2>/dev/null || exhausted=\$now
  elif [ "\$quota" -le 0 ] 2>/dev/null; then
    exhausted=0
  fi

  if [ "\$exhausted" -gt 0 ] 2>/dev/null; then
    fwmark=\$(awk -v id="\$client" "\$program" "\$config" 2>/dev/null)
    [ -n "\$fwmark" ] && echo "\$fwmark" >> "\$dir/held.new"
  fi

  echo "\$client \$used \$last \$mark \$opened \$exhausted" >> "\$dir/state.new"
done < "\$dir/limits"

mv "\$dir/state.new" "\$dir/state"
rm -f "\$dir/release"

if iptables -F AMN_HOLD_OUT 2>/dev/null && iptables -F AMN_HOLD_IN 2>/dev/null
then
  while read -r fwmark || [ -n "\$fwmark" ]; do
    [ -n "\$fwmark" ] || continue
    iptables -A AMN_HOLD_OUT -m mark --mark "\$fwmark" -j DROP
    iptables -A AMN_HOLD_IN -m connmark --mark "\$fwmark" -j DROP
  done < "\$dir/held.new"
fi
rm -f "\$dir/held.new"

date -u +%s > "\$dir/swept"
''';

  static const String _countersProgram = r'''
$2 == "-A" && ($3 == "AMN_LIMITS_OUT" || $3 == "AMN_LIMITS_IN") {
  id = ""
  for (i = 4; i < NF; i++) if ($i == "--comment") id = $(i + 1)
  gsub(/"/, "", id)
  if (id == "") next
  counters = $1
  sub(/^\[/, "", counters)
  sub(/\]$/, "", counters)
  split(counters, pair, ":")
  bytes[id] += pair[2]
}
END { for (id in bytes) print id, bytes[id] }''';

  static const String _markOfProgram = r'''
{ doc = doc $0 "\n" }
END {
  pos = index(doc, "\"" id "\"")
  if (pos == 0) exit
  start = pos
  while (start > 1 && substr(doc, start, 1) != "{") start--
  stop = pos
  while (stop <= length(doc) && substr(doc, stop, 1) != "}") stop++
  body = substr(doc, start + 1, stop - start - 1)
  if (index(body, "{") > 0 || index(body, "}") > 0) exit
  if (match(body, /"fwmark"[ \t\r\n]*:[ \t\r\n]*[0-9]+/)) {
    value = substr(body, RSTART, RLENGTH)
    sub(/^[^:]*:[ \t\r\n]*/, "", value)
    print value
  }
}''';
}

bool shapesTraffic(Map<String, AccessLimitEntry> limits, int? ceiling) =>
    ceiling != null ||
    limits.values.any((entry) => entry.limit.rateKbits != null);
