import 'dart:convert';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/server/server_patch.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../ssh/ssh_session.dart';
import 'docker_output.dart';
import 'legacy_names.dart';

const AppLogger _logger = AppLogger('patch');

/// The host half of a patch, run by the [agentName] container in the machine's
/// namespaces so it survives reboots with or without systemd. Hooks are named
/// after the container too, since the directory is shared.
abstract final class PatchHostHooks {
  static const String directory = '$verqisDirectory/host-patches';

  /// The container half of every patch, kept to re-apply after a rebuild.
  static const String containerDirectory = '$verqisDirectory/container-patches';

  static const String agentName = 'verqis-patches';

  /// Busybox brings `nsenter` and `flock`, the rest is the machine's own.
  static const String agentImage = 'docker.io/library/alpine:3';

  static const String agentScript = '$verqisDirectory/host-patches.sh';

  /// Bump when [agentRunCommand] changes, so an older agent is recreated.
  static const String agentRevision = '1';

  static const String agentLabel = 'io.verqis.patches';

  static const String marker = '# verqis host patches 1';

  static String hookPath(String container, ServerPatchId id) =>
      '$directory/$container.${id.wireName}.sh';

  static String schedulePath(String container, ServerPatchId id) =>
      '$directory/$container.${id.wireName}.schedule';

  static String containerHookPath(String container, ServerPatchId id) =>
      '$containerDirectory/$container.${id.wireName}.sh';

  /// Hooks run under one lock, otherwise `iptables` passes interleave, and
  /// with stdin from `/dev/null`, otherwise they swallow the event stream.
  /// `PATH` gains NixOS's directories.
  static const String agentScriptText =
      '''
#!/bin/sh
$marker
#
# Written by the Verqis client. Runs in the $agentName container and does, in
# the namespaces of the machine, what a boot unit, a watcher and timers would do
# under systemd.

hooks=$directory
container_hooks=$containerDirectory
lock=/tmp/host-patches.lock
stamps=/tmp/host-patches-stamps

PATH=\$PATH:/run/wrappers/bin:/run/current-system/sw/bin
export PATH

host() {
  nsenter -t 1 -m -u -i -n -- "\$@"
}

run_hook() {
  flock "\$lock" nsenter -t 1 -m -u -i -n -- sh "\$1" < /dev/null \\
    || echo "host patch: \$1 failed"
}

watch_starts() {
  host docker events --filter type=container --filter event=start \\
    --format '{{.Actor.Attributes.name}}' \\
  | while read -r name; do
    [ -n "\$name" ] || continue
    for hook in "\$hooks/\$name".*.sh; do
      [ -f "\$hook" ] || continue
      run_hook "\$hook"
    done

    # stdin is redirected from the hook on purpose: docker exec -i reads the
    # shell's stdin to the end, and here that stdin is the stream of events.
    attempt=0
    while [ "\$attempt" -lt 30 ]; do
      running=\$(host docker inspect -f '{{.State.Running}}' "\$name" 2>/dev/null)
      [ "\$running" = "true" ] && break
      attempt=\$((attempt + 1))
      sleep 1
    done
    for hook in "\$container_hooks/\$name".*.sh; do
      [ -f "\$hook" ] || continue
      host docker exec -i "\$name" sh -s < "\$hook" \\
        || echo "container patch: \$hook failed"
    done
  done
}

due_of() {
  read -r kind value < "\$1" || return 1
  set -- \$(host date '+%s %H %M %S')
  now=\$1
  since=\$(( \${2#0} * 3600 + \${3#0} * 60 + \${4#0} ))
  case "\$kind" in
    every) echo \$(( now - now % (value * 60) )) ;;
    daily)
      day=\$(( now - since + value * 3600 ))
      [ "\$day" -gt "\$now" ] && day=\$(( day - 86400 ))
      echo "\$day"
      ;;
    *) return 1 ;;
  esac
}

run_schedules() {
  mkdir -p "\$stamps"
  while :; do
    for plan in "\$hooks"/*.schedule; do
      [ -f "\$plan" ] || continue
      hook=\${plan%.schedule}.sh
      [ -f "\$hook" ] || continue
      due=\$(due_of "\$plan") || continue
      stamp=\$stamps/\${plan##*/}
      if [ -f "\$stamp" ] && [ "\$due" -gt "\$(cat "\$stamp")" ]; then
        run_hook "\$hook"
      fi
      echo "\$due" > "\$stamp"
    done
    sleep 60
  done
}

case "\$1" in
  run) run_hook "\$2"; exit ;;
  due) due_of "\$2"; exit ;;
esac

(while :; do watch_starts; sleep 5; done) &
run_schedules &

for hook in "\$hooks"/*.sh; do
  [ -f "\$hook" ] || continue
  run_hook "\$hook"
done

wait
''';

  /// `json-file` and a full image name, so that podman accepts it too.
  static const String agentRunCommand =
      'sudo docker rm -f $agentName > /dev/null 2>&1; '
      'sudo docker run -d --name $agentName --restart always '
      '--privileged --pid host --network host '
      '--log-driver json-file --log-opt max-size=1m --log-opt max-file=1 '
      '--label $agentLabel=$agentRevision '
      '-v $verqisDirectory:$verqisDirectory:ro '
      '$agentImage sh $agentScript';

  static const String agentStateCommand =
      "sudo docker inspect -f '{{.State.Running}} "
      '{{index .Config.Labels "$agentLabel"}}\' $agentName 2>/dev/null || true';

  static String runHookCommand(String hook) =>
      'sudo docker exec $agentName sh $agentScript run $hook';
}

sealed class HostSchedule {
  const HostSchedule();

  String get line;

  static HostSchedule? parse(String text) {
    final parts = text.trim().split(RegExp(r'\s+'));
    if (parts.length != 2) return null;
    final value = int.tryParse(parts.last);
    if (value == null) return null;
    return switch (parts.first) {
      'every' when value > 0 => EveryMinutes(value),
      'daily' when value >= 0 && value < 24 => DailyAt(value),
      _ => null,
    };
  }
}

/// As `OnCalendar=*:0/N`.
final class EveryMinutes extends HostSchedule {
  const EveryMinutes(this.minutes);

  final int minutes;

  @override
  String get line => 'every $minutes';

  @override
  bool operator ==(Object other) =>
      other is EveryMinutes && other.minutes == minutes;

  @override
  int get hashCode => Object.hash(EveryMinutes, minutes);
}

/// By the machine's own clock and time zone.
final class DailyAt extends HostSchedule {
  const DailyAt(this.hour);

  final int hour;

  @override
  String get line => 'daily $hour';

  @override
  bool operator ==(Object other) => other is DailyAt && other.hour == hour;

  @override
  int get hashCode => Object.hash(DailyAt, hour);
}

/// The agent starts with the daemon, not after the container.
String waitForContainer(String container) =>
    '''
attempt=0
while [ "\$attempt" -lt 60 ]; do
  running=\$(docker inspect -f '{{.State.Running}}' $container 2>/dev/null)
  [ "\$running" = "true" ] && break
  attempt=\$((attempt + 1))
  sleep 1
done
''';

Future<bool> hasSystemd(SshSession session) async {
  final result = await session.run('command -v systemctl || true');
  return result.stdout.contains('systemctl');
}

/// Idempotent: an unchanged script and a current agent are left alone.
Future<void> installHostRunner(SshSession session) async {
  await _moveLegacyHost(session);
  await migrateLegacyHostUnits(session);
  await session.run(
    'sudo mkdir -p ${PatchHostHooks.directory} '
    '${PatchHostHooks.containerDirectory}',
  );

  final scriptChanged =
      await readHostFile(session, PatchHostHooks.agentScript) !=
      PatchHostHooks.agentScriptText;
  if (scriptChanged) {
    await writeHostFile(
      session,
      PatchHostHooks.agentScript,
      PatchHostHooks.agentScriptText,
      mode: '0755',
    );
  }

  final state = _agentStateOf(
    (await session.run(PatchHostHooks.agentStateCommand)).stdout,
  );
  switch (state) {
    case _AgentState.current when scriptChanged:
      await session.run('sudo docker restart ${PatchHostHooks.agentName}');
    case _AgentState.current:
      break;
    case _AgentState.absent || _AgentState.stale:
      final started = await session.run(PatchHostHooks.agentRunCommand);
      final now = _agentStateOf(
        (await session.run(PatchHostHooks.agentStateCommand)).stdout,
      );
      if (now != _AgentState.current) {
        _logger.warning(
          'The patch agent did not start:\n'
          '${dockerFailureTail(started.output).join('\n')}',
        );
        throw const PatchFailure(PatchFailureReason.hostAgentNotRunning);
      }
  }
}

/// An older client's agent and files go too.
Future<void> removeHostRunner(SshSession session) async {
  await _removeLegacyHostUnits(session);
  await session.run(
    'sudo docker rm -f ${PatchHostHooks.agentName} '
    '${_LegacyHostLayout.agentName} > /dev/null 2>&1; '
    'sudo rm -f ${PatchHostHooks.agentScript} '
    '${_LegacyHostLayout.agentScript}; '
    'sudo rm -rf ${PatchHostHooks.directory} '
    '${PatchHostHooks.containerDirectory} '
    '${_LegacyHostLayout.directory} ${_LegacyHostLayout.containerDirectory}',
  );
}

enum _AgentState { absent, stale, current }

_AgentState _agentStateOf(String output) {
  final line = output.trim();
  if (line.isEmpty) return _AgentState.absent;
  return line == 'true ${PatchHostHooks.agentRevision}'
      ? _AgentState.current
      : _AgentState.stale;
}

/// Without [schedule], an earlier schedule is removed.
Future<void> writeHostHook({
  required SshSession session,
  required String container,
  required ServerPatchId id,
  required String hook,
  HostSchedule? schedule,
}) async {
  await writeHostFile(
    session,
    PatchHostHooks.hookPath(container, id),
    hook,
    mode: '0755',
  );
  if (schedule == null) {
    await session.run(
      'sudo rm -f ${PatchHostHooks.schedulePath(container, id)}',
    );
  } else {
    await writeHostFile(
      session,
      PatchHostHooks.schedulePath(container, id),
      '${schedule.line}\n',
      mode: '0644',
    );
  }
}

Future<void> removeHostHook({
  required SshSession session,
  required String container,
  required ServerPatchId id,
}) async {
  final legacy = LegacyHostUnits.timerOf(container, id);
  final timer = legacy == null
      ? ''
      : '; if [ -f ${LegacyHostUnits.path('$legacy.timer')} ]; then '
            'sudo systemctl disable --now $legacy.timer 2>/dev/null; '
            'sudo rm -f ${LegacyHostUnits.path('$legacy.timer')} '
            '${LegacyHostUnits.path('$legacy.service')}; '
            'sudo systemctl daemon-reload 2>/dev/null; fi';
  await session.run(
    'sudo rm -f ${PatchHostHooks.hookPath(container, id)} '
    '${PatchHostHooks.schedulePath(container, id)}$timer',
  );
}

/// Prints `timer=1` for an agent schedule, where an older client put it
/// included, or a not yet migrated legacy timer.
String scheduledProbe(String container, ServerPatchId id) {
  final legacy = LegacyHostUnits.timerOf(container, id);
  final orLegacy = legacy == null
      ? ''
      : ' || sudo test -f ${LegacyHostUnits.path('$legacy.timer')}';
  final schedule = PatchHostHooks.schedulePath(container, id);
  return '{ sudo test -f $schedule || sudo test -f ${legacyPathOf(schedule)}'
      '$orLegacy ; } && echo timer=1 || echo timer=0';
}

Future<void> writeContainerHookOnHost({
  required SshSession session,
  required String container,
  required ServerPatchId id,
  required String hook,
}) => writeHostFile(
  session,
  PatchHostHooks.containerHookPath(container, id),
  hook,
  mode: '0755',
);

Future<void> removeContainerHookFromHost({
  required SshSession session,
  required String container,
  required ServerPatchId id,
}) async {
  await session.run(
    'sudo rm -f ${PatchHostHooks.containerHookPath(container, id)}',
  );
}

/// Counts container halves too: they need the watcher to survive a rebuild.
/// An older client's count where they still lie.
Future<bool> hasHostHooks(SshSession session) async {
  final result = await session.run(
    'ls -1 ${PatchHostHooks.directory} ${PatchHostHooks.containerDirectory} '
    '${_LegacyHostLayout.directory} ${_LegacyHostLayout.containerDirectory} '
    '2>/dev/null',
  );
  return result.stdout.contains('.sh');
}

/// Where older clients kept the agent and its hooks, under the original's
/// directory. Recognised, and moved by [adoptLegacyHost].
abstract final class _LegacyHostLayout {
  static const String agentName = 'amnezia-patches';
  static const String agentScript = '$legacyVerqisDirectory/host-patches.sh';
  static const String directory = '$legacyVerqisDirectory/host-patches';
  static const String containerDirectory =
      '$legacyVerqisDirectory/container-patches';

  /// The directories under [legacyVerqisDirectory] that moved whole.
  static const List<String> moved = [
    'host-patches',
    'container-patches',
    'pqpsk',
  ];
}

/// A machine an older client set up gets Verqis's names: the second entrance
/// renamed, the agent's files moved, and a new agent where the old one ran.
/// Idempotent, and nothing to do on a machine already moved.
Future<void> adoptLegacyHost(SshSession session) async {
  if (await _moveLegacyHost(session) && await hasHostHooks(session)) {
    await installHostRunner(session);
  }
}

/// True when the old agent was taken down, which only a new one replaces.
Future<bool> _moveLegacyHost(SshSession session) async {
  final result = await session.run(
    'sudo sh -c ${quoteForShell(legacyHostMove)}',
  );
  return result.stdout.contains(_legacyAgentRemoved);
}

const String _legacyAgentRemoved = 'legacy_agent=removed';

/// Copies without overwriting, so what this client already wrote wins. A hook
/// keeps the rule tags it lays, its rules stay in place until the next apply.
final String legacyHostMove = () {
  final alt = DockerContainer.awgAlt.wireName;
  final legacyAlt = DockerContainer.awgAlt.legacyWireName ?? alt;
  const legacy = legacyVerqisDirectory;
  const current = verqisDirectory;
  final directories = _LegacyHostLayout.moved.join('|');
  return '''
moved=
if docker inspect $legacyAlt > /dev/null 2>&1 && ! docker inspect $alt > /dev/null 2>&1; then
  docker rename $legacyAlt $alt && moved=1
fi
if docker image inspect $legacyAlt > /dev/null 2>&1 && ! docker image inspect $alt > /dev/null 2>&1; then
  docker tag $legacyAlt $alt && docker rmi $legacyAlt > /dev/null 2>&1
fi
if [ -d $legacy/$legacyAlt ] && [ ! -e $legacy/$alt ]; then
  mv $legacy/$legacyAlt $legacy/$alt
fi
if docker inspect ${_LegacyHostLayout.agentName} > /dev/null 2>&1; then
  docker rm -f ${_LegacyHostLayout.agentName} > /dev/null 2>&1
  echo $_legacyAgentRemoved
fi
rm -f ${_LegacyHostLayout.agentScript}
for name in ${_LegacyHostLayout.moved.join(' ')}; do
  [ -d "$legacy/\$name" ] || continue
  mkdir -p "$current/\$name"
  cp -an "$legacy/\$name/." "$current/\$name/" && rm -rf "$legacy/\$name"
  moved=1
done
for dir in ${[for (final name in _LegacyHostLayout.moved) '$current/$name'].join(' ')}; do
  for old in "\$dir/$legacyAlt" "\$dir/$legacyAlt".*; do
    [ -e "\$old" ] || continue
    new="\$dir/$alt\${old#"\$dir/$legacyAlt"}"
    if [ -e "\$new" ]; then rm -rf "\$old"; else mv "\$old" "\$new"; fi
    moved=1
  done
done
[ -n "\$moved" ] || exit 0
for file in ${PatchHostHooks.directory}/*.sh ${PatchHostHooks.containerDirectory}/*.sh; do
  [ -f "\$file" ] || continue
  sed -i -E -e 's#$legacy/($directories)/#$current/\\1/#g' \\
    -e 's/$legacyAlt/$alt/g' \\
    -e 's/(amnezia-[a-z]+):$alt:/\\1:$legacyAlt:/g' "\$file"
done
''';
}();

/// Systemd units older clients installed, known so they can be removed.
abstract final class LegacyHostUnits {
  static const String directory = '/etc/systemd/system';
  static const String boot = 'amnezia-patches.service';
  static const String watch = 'amnezia-patches-watch.service';
  static const String bootScript = '/opt/amnezia/run-host-patches.sh';
  static const String watchScript = '/opt/amnezia/watch-host-patches.sh';

  static const Map<ServerPatchId, String> _timerPrefixes = {
    ServerPatchId.keyExpiry: 'amnezia-key-expiry-',
    ServerPatchId.accessLimits: 'amnezia-access-limits-',
  };

  static String path(String unit) => '$directory/$unit';

  static String? timerOf(String container, ServerPatchId id) =>
      switch (_timerPrefixes[id]) {
        final prefix? => '$prefix$container',
        null => null,
      };

  static (String container, ServerPatchId id)? ownerOf(String fileName) {
    if (!fileName.endsWith('.timer')) return null;
    final unit = fileName.substring(0, fileName.length - '.timer'.length);
    for (final MapEntry(key: id, value: prefix) in _timerPrefixes.entries) {
      if (unit.startsWith(prefix) && unit.length > prefix.length) {
        return (unit.substring(prefix.length), id);
      }
    }
    return null;
  }

  static bool isOurs(String fileName) =>
      fileName == boot ||
      fileName == watch ||
      _timerPrefixes.values.any(
        (prefix) =>
            fileName.startsWith(prefix) &&
            (fileName.endsWith('.timer') || fileName.endsWith('.service')),
      );
}

HostSchedule? scheduleOfLegacyTimer(String unitText) {
  for (final line in const LineSplitter().convert(unitText)) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('OnCalendar=')) continue;
    final calendar = trimmed.substring('OnCalendar='.length);
    if (RegExp(r'^\*:0/(\d+)$').firstMatch(calendar) case final match?) {
      return HostSchedule.parse('every ${match.group(1)}');
    }
    if (RegExp(r'^\*-\*-\* (\d{2}):00:00$').firstMatch(calendar)
        case final match?) {
      return HostSchedule.parse('daily ${int.parse(match.group(1)!)}');
    }
  }
  return null;
}

/// Runs on apply, never on scan: a scan must not change the machine.
Future<void> migrateLegacyHostUnits(SshSession session) async {
  final units = await _legacyUnitsOn(session);
  for (final unit in units) {
    if (LegacyHostUnits.ownerOf(unit) case (final container, final id)) {
      await _carrySchedule(session, unit, container, id);
    }
  }
  await _dropLegacy(session, units);
}

Future<void> _carrySchedule(
  SshSession session,
  String unit,
  String container,
  ServerPatchId id,
) async {
  final schedule = scheduleOfLegacyTimer(
    await readHostFile(session, LegacyHostUnits.path(unit)),
  );
  if (schedule == null) return;
  await writeHostFile(
    session,
    PatchHostHooks.schedulePath(container, id),
    '${schedule.line}\n',
    mode: '0644',
  );
}

Future<void> _removeLegacyHostUnits(SshSession session) async =>
    _dropLegacy(session, await _legacyUnitsOn(session));

Future<List<String>> _legacyUnitsOn(SshSession session) async {
  final listing = await session.run(
    'ls -1 ${LegacyHostUnits.directory} 2>/dev/null || true',
  );
  return [
    for (final line in const LineSplitter().convert(listing.stdout))
      if (LegacyHostUnits.isOurs(line.trim())) line.trim(),
  ];
}

Future<void> _dropLegacy(SshSession session, List<String> units) async {
  final paths = [for (final unit in units) LegacyHostUnits.path(unit)];
  final disable = units.isEmpty
      ? ''
      : 'sudo systemctl disable --now ${units.join(' ')} 2>/dev/null; '
            'sudo rm -f ${paths.join(' ')}; '
            'sudo systemctl daemon-reload 2>/dev/null; ';
  await session.run(
    '${disable}sudo rm -f ${LegacyHostUnits.bootScript} '
    '${LegacyHostUnits.watchScript}',
  );
}

/// An absent file reads as empty.
Future<String> readHostFile(SshSession session, String path) async {
  final result = await session.run('sudo cat $path 2>/dev/null || true');
  return result.stdout;
}

/// Staged in `/tmp` and moved with `sudo`, as `/opt/verqis` belongs to root.
/// The name is random, otherwise it could be waiting there as a symlink.
Future<void> writeHostFile(
  SshSession session,
  String path,
  String text, {
  required String mode,
}) async {
  final staged = '/tmp/verqis-patch-${newLocalId(8)}.tmp';
  await session.uploadFile(staged, utf8.encode(text));
  await session.run('sudo install -D -m $mode $staged $path');
  await session.run('rm -f $staged');
}
