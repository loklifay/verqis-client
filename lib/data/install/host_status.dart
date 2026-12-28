import 'package:meta/meta.dart';

import '../../domain/protocol/vpn_protocol.dart';
import '../../domain/service/service_container.dart';
import '../ssh/container_runtime.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'awg_source_image.dart';
import 'container_paths.dart';
import 'image_architecture.dart';
import 'legacy_names.dart';
import 'tunnel_readiness.dart';

/// A container as `docker ps` reports it. On FreeBSD, the tunnel on the host.
@immutable
final class HostContainer {
  const HostContainer({
    required this.name,
    required this.running,
    required this.status,
    required this.logCommand,
    required this.restartCommand,
    this.keepsLog = true,
    this.image,
    this.downInterface,
  });

  final String name;
  final bool running;

  /// The tunnel interface a running container stands without (upstream
  /// #3515): `docker ps` says up while no client can connect.
  final String? downInterface;

  bool get healthy => running && downInterface == null;

  /// Read inside the container, so only a running one has it.
  final ContainerImage? image;

  HostContainer withImage(ContainerImage image) => HostContainer(
    name: name,
    running: running,
    status: status,
    logCommand: logCommand,
    restartCommand: restartCommand,
    keepsLog: keepsLog,
    image: image,
    downInterface: downInterface,
  );

  /// False under `--log-driver none`, which our containers run with:
  /// `docker logs` has nothing to read.
  final bool keepsLog;

  /// Unparsed, since the exit code and the reason are what matter.
  final String status;

  /// Console lines, chosen by the machine rather than by the screen.
  final String logCommand;
  final String restartCommand;
}

/// What a container's image is made of (upstream #3366): an update of the
/// host's packages leaves all of it as it was.
@immutable
final class ContainerImage {
  const ContainerImage({
    required this.system,
    this.builtAt,
    this.core,
    this.awgEngine,
    this.awgPatch,
    this.go,
    this.rebuiltOn,
    this.rebuiltCore,
    this.rebuiltPatch,
  });

  /// `ID VERSION_ID` of its os-release, as `alpine 3.15.11`.
  final String system;
  final DateTime? builtAt;

  /// The XRay core's version, where the container runs one.
  final String? core;

  /// The labels an AmneziaWG image built from our sources carries, none on
  /// the original's `amneziavpn/amneziawg-go`.
  final String? awgEngine;
  final int? awgPatch;
  final String? go;

  /// The system a rebuild would base it on, where its Dockerfile names one.
  final String? rebuiltOn;

  /// The XRay release its Dockerfile downloads.
  final String? rebuiltCore;

  /// The engine patch a rebuild compiles in, for a container built from our
  /// sources only.
  final int? rebuiltPatch;

  ContainerImage withRebuild(RebuildOutcome rebuild) => ContainerImage(
    system: system,
    builtAt: builtAt,
    core: core,
    awgEngine: awgEngine,
    awgPatch: awgPatch,
    go: go,
    rebuiltOn: rebuild.base,
    rebuiltCore: rebuild.core,
    rebuiltPatch: rebuild.patch,
  );

  /// A rebuild would bring a known lag up to date: an engine patch this image
  /// lacks, or an older XRay core. Dates and advisories are not judged.
  bool get behind {
    if (rebuiltPatch case final wanted? when (awgPatch ?? 0) < wanted) {
      return true;
    }
    final now = _numbers(core ?? '');
    final then = _numbers(rebuiltCore ?? '');
    return now != null && then != null && _less(now, then);
  }

  /// A rebuild would move it to a newer branch of the same system.
  bool get outdated {
    final now = _distribution(system);
    final then = _distribution(rebuiltOn ?? '');
    if (now == null || then == null || now.id != then.id) return false;
    return _less(now.version, then.version);
  }
}

typedef RebuildOutcome = ({String? base, String? core, int? patch});

/// Compared as far as [then] goes: `3.15.11` is not behind `3.15`.
bool _less(List<int> now, List<int> then) {
  for (var index = 0; index < then.length; index++) {
    final current = index < now.length ? now[index] : 0;
    if (current != then[index]) return current < then[index];
  }
  return false;
}

List<int>? _numbers(String version) {
  final text = version.trim().replaceFirst(RegExp('^v'), '');
  if (text.isEmpty) return null;
  final numbers = <int>[];
  for (final part in text.split('.')) {
    final number = int.tryParse(part);
    if (number == null) return null;
    numbers.add(number);
  }
  return numbers;
}

({String id, List<int> version})? _distribution(String text) {
  final parts = text.trim().split(' ');
  if (parts.length != 2 || parts[0].isEmpty) return null;
  final version = _numbers(parts[1]);
  if (version == null) return null;
  return (id: parts[0], version: version);
}

/// The XRay release a Dockerfile downloads, as `26.10.31`.
String? xrayReleaseOf(String dockerfile) => RegExp(
  r'^\s*ARG\s+XRAY_RELEASE="?v?([0-9.]+)"?',
  multiLine: true,
).firstMatch(dockerfile)?.group(1);

/// The distribution the last stage of [dockerfile] starts from, as `alpine
/// 3.24`. Null for an image of someone else's.
String? distributionBaseOf(String dockerfile) {
  final from = RegExp(
    r'^\s*FROM\s+(?:--\S+\s+)*(\S+)',
    multiLine: true,
  ).allMatches(dockerfile).lastOrNull?.group(1);
  if (from == null) return null;
  final reference = from.split('@').first.replaceFirst('docker.io/', '');
  final match = RegExp(r'^(?:library/)?(alpine|debian|ubuntu):(\d+(?:\.\d+)*)')
      .firstMatch(reference);
  if (match == null) return null;
  return '${match.group(1)} ${match.group(2)}';
}

@immutable
final class HostPort {
  const HostPort({
    required this.transport,
    required this.port,
    required this.address,
    required this.process,
  });

  final String transport;
  final int port;

  final String address;

  final String process;

  bool get public =>
      !address.startsWith('127.') && address != '[::1]' && address != '::1';
}

enum HostFirewall { absent, active, inactive, unreadable }

/// Counters are since boot.
@immutable
final class HostInterface {
  const HostInterface({
    required this.name,
    required this.receivedBytes,
    required this.sentBytes,
  });

  final String name;
  final int receivedBytes;
  final int sentBytes;
}

@immutable
final class HostStatus {
  const HostStatus({
    this.hostName = '',
    this.operatingSystem = '',
    this.kernel = '',
    this.uptime = Duration.zero,
    this.load = const <double>[],
    this.processors = 0,
    this.memoryTotal = 0,
    this.memoryAvailable = 0,
    this.diskTotal = 0,
    this.diskFree = 0,
    this.containers = const <HostContainer>[],
    this.ports = const <HostPort>[],
    this.firewall = HostFirewall.absent,
    this.interfaces = const <HostInterface>[],
  });

  final String hostName;
  final String operatingSystem;
  final String kernel;
  final Duration uptime;

  /// One, five and fifteen minutes.
  final List<double> load;

  final int processors;
  final int memoryTotal;
  final int memoryAvailable;
  final int diskTotal;
  final int diskFree;
  final List<HostContainer> containers;
  final List<HostPort> ports;

  final HostFirewall firewall;

  final List<HostInterface> interfaces;

  bool get isEmpty => hostName.isEmpty && kernel.isEmpty && containers.isEmpty;

  HostStatus withContainers(List<HostContainer> containers) => HostStatus(
    hostName: hostName,
    operatingSystem: operatingSystem,
    kernel: kernel,
    uptime: uptime,
    load: load,
    processors: processors,
    memoryTotal: memoryTotal,
    memoryAvailable: memoryAvailable,
    diskTotal: diskTotal,
    diskFree: diskFree,
    containers: containers,
    ports: ports,
    firewall: firewall,
    interfaces: interfaces,
  );
}

/// One round trip of `key value` lines. A missing tool omits its line.
final String _hostStatusCommand = '$_dockerHostLines${_tunnelLines()}';

const String _dockerHostLines = r'''
echo "host $(hostname 2>/dev/null)"
. /etc/os-release 2>/dev/null && echo "os $PRETTY_NAME"
echo "kernel $(uname -r 2>/dev/null)"
echo "uptime $(cut -d' ' -f1 /proc/uptime 2>/dev/null)"
echo "load $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
echo "cpu $(nproc 2>/dev/null)"
awk '/^MemTotal:/ {total=$2} /^MemAvailable:/ {available=$2} END {print "memory", total * 1024, available * 1024}' /proc/meminfo 2>/dev/null
df -B1 --output=size,avail / 2>/dev/null | awk 'NR == 2 {print "disk", $1, $2}'
sudo docker ps -a --format '{{.Names}}\t{{.State}}\t{{.Status}}' 2>/dev/null | sed 's/^/container /'
sudo docker inspect --format '{{.Name}} {{.HostConfig.LogConfig.Type}}' $(sudo docker ps -aq) 2>/dev/null | sed 's|^/||; s/^/log /'
for name in $(sudo docker ps --format '{{.Names}}' 2>/dev/null | grep -E '^(amnezia|verqis)-'); do image=$(sudo docker inspect -f '{{.Image}}' "$name" 2>/dev/null); printf 'image %s\t%s\t%s\t%s\t%s\n' "$name" "$(sudo docker image inspect -f '{{.Created}}' "$image" 2>/dev/null)" "$(sudo docker exec "$name" sh -c '. /etc/os-release 2>/dev/null; echo "$ID $VERSION_ID"' 2>/dev/null)" "$(sudo docker exec "$name" sh -c 'command -v xray > /dev/null && xray version | head -n 1' 2>/dev/null)" "$(sudo docker image inspect -f '{{index .Config.Labels "org.verqis.awg-engine"}}|{{index .Config.Labels "org.verqis.awg-patch"}}|{{index .Config.Labels "org.verqis.go"}}' "$image" 2>/dev/null)"; done
sudo ss -lntupH 2>/dev/null | awk '{print "port", $1, $5, $7}'
command -v ufw >/dev/null 2>&1 && echo "firewall ufw $(sudo env LC_ALL=C ufw status 2>/dev/null | head -n 1)"
awk 'NR > 2 {gsub(":", "", $1); if ($1 != "lo") print "interface", $1, $2, $10}' /proc/net/dev 2>/dev/null
''';

/// `tunnel <name> log` where `start.sh` left what `up` said, the only log under
/// `--log-driver none`, and `tunnel <name> down` where a configured interface
/// is missing. Reads `/sys`, as the original's images may lack `ip`.
String _tunnelLines() => [
  for (final container in DockerContainer.wireGuardFamily)
    if (containerPathsOf(container) case final paths)
      "sudo docker exec ${container.wireName} sh -c '"
          '${testEitherPath('-s', tunnelStartupLog)} && echo log; '
          '[ -s ${paths.config} ] && [ ! -e /sys/class/net/${paths.interface} ] '
          "&& echo down ${paths.interface}' "
          '2>/dev/null | sed "s/^/tunnel ${container.wireName} /"',
].join('\n');

/// The same keys as [_hostStatusCommand]. `netstat -ibn` leaves the address
/// column empty for `awg0`, so the byte counters are counted from the end.
final String freeBsdHostStatusCommand = () {
  final paths = containerPathsOf(DockerContainer.awg2);
  return '''
echo "host \$(hostname 2>/dev/null)"
. /etc/os-release 2>/dev/null && echo "os \$PRETTY_NAME"
echo "kernel \$(uname -r 2>/dev/null)"
echo "uptime \$((\$(date +%s) - \$(sysctl -n kern.boottime | sed -E 's/^\\{ sec = ([0-9]+),.*/\\1/')))"
echo "load \$(sysctl -n vm.loadavg | tr -d '{}')"
echo "cpu \$(sysctl -n hw.ncpu)"
echo "memory \$(sysctl -n hw.physmem) \$(((\$(sysctl -n vm.stats.vm.v_free_count) + \$(sysctl -n vm.stats.vm.v_inactive_count)) * \$(sysctl -n hw.pagesize)))"
df -k / 2>/dev/null | awk 'NR == 2 {print "disk", \$2 * 1024, \$4 * 1024}'
if sudo test -s ${paths.config}; then if ifconfig ${paths.interface} > /dev/null 2>&1; then echo "container ${DockerContainer.awg2.wireName}\trunning\t${paths.interface} up"; else echo "container ${DockerContainer.awg2.wireName}\tstopped\t${paths.interface} down"; fi; fi
sudo sockstat -46l 2>/dev/null | awk 'NR > 1 {print "port", \$5, \$6, \$2}'
kldstat -q -m pf && echo "firewall pf \$(sudo pfctl -s info 2>/dev/null | awk '/^Status:/ {print \$2}')"
netstat -ibn 2>/dev/null | awk '\$3 ~ /^<Link/ && \$1 != "lo0" {print "interface", \$1, \$(NF - 4), \$(NF - 1)}'
''';
}();

Future<HostStatus> readHostStatus(
  SshSession session, {
  ScriptRegistry scripts = const ScriptRegistry(),
}) async {
  final runtime = await session.runtime();
  final result = await session.run(switch (runtime) {
    DockerRuntime() => _hostStatusCommand,
    FreeBsdHostRuntime() => freeBsdHostStatusCommand,
  });
  final status = hostStatusOf(result.output, runtime: runtime);
  final rebuilds = <String, RebuildOutcome>{
    for (final container in status.containers)
      if (container.image != null)
        container.name: ?await _rebuildOf(container.name, scripts),
  };
  if (rebuilds.isEmpty) return status;
  return status.withContainers([
    for (final container in status.containers)
      switch ((container.image, rebuilds[container.name])) {
        (final ContainerImage image, final RebuildOutcome rebuild) =>
          container.withImage(image.withRebuild(rebuild)),
        _ => container,
      },
  ]);
}

/// What the Dockerfile this build would use gives the container. A name it
/// does not know has none.
Future<RebuildOutcome?> _rebuildOf(String name, ScriptRegistry scripts) async {
  if (DockerContainer.fromWireName(name) case final container?) {
    final dockerfile = await scripts.dockerfileFor(container);
    return (
      base: distributionBaseOf(dockerfile),
      core: xrayReleaseOf(dockerfile),
      // `awg_legacy` is the original's image and never built from our sources.
      patch: compilesOnServer(scriptFolder(container))
          ? awgEnginePatchRevision
          : null,
    );
  }
  if (ServiceContainer.fromWireName(name) case final service?) {
    final dockerfile = await scripts.forFolder(
      ContainerScript.dockerfile,
      service.scriptFolder,
    );
    return (base: distributionBaseOf(dockerfile), core: null, patch: null);
  }
  return null;
}

/// The tunnel is restarted by hand rather than by `service amnezia`, which
/// would take the owner's own interfaces down too.
({String log, String restart}) _containerCommands(
  ContainerRuntime runtime,
  String name,
) {
  switch (runtime) {
    case DockerRuntime():
      return (
        log: 'sudo docker logs --tail 200 $name',
        restart: 'sudo docker restart $name',
      );
    case FreeBsdHostRuntime():
      final paths = containerPathsOf(DockerContainer.awg2);
      return (
        log: 'sudo tail -n 200 $tunnelStartupLog',
        restart:
            'sudo awg-quick down ${paths.config} > /dev/null 2>&1; '
            'sudo sh -c "awg-quick up ${paths.config} '
            '> $tunnelStartupLog 2>&1"; ifconfig ${paths.interface}',
      );
  }
}

String _startupLogCommand(String name) =>
    "sudo docker exec $name sh -c 'tail -n 200 $tunnelStartupLog "
    "2>/dev/null || tail -n 200 ${legacyPathOf(tunnelStartupLog)}'";

/// Skips unknown lines: `sudo` writes into the same stream.
HostStatus hostStatusOf(
  String output, {
  ContainerRuntime runtime = const DockerRuntime(),
}) {
  var hostName = '';
  var operatingSystem = '';
  var kernel = '';
  var uptime = Duration.zero;
  var load = const <double>[];
  var processors = 0;
  var memoryTotal = 0;
  var memoryAvailable = 0;
  var diskTotal = 0;
  var diskFree = 0;
  var firewall = HostFirewall.absent;
  final containers = <HostContainer>[];
  final unlogged = <String>{};
  final startupLogged = <String>{};
  final downInterfaces = <String, String>{};
  final images = <String, ContainerImage>{};
  final ports = <HostPort>[];
  final interfaces = <HostInterface>[];

  for (final line in output.split('\n')) {
    final trimmed = line.trim();
    final space = trimmed.indexOf(' ');
    if (space <= 0) continue;
    final key = trimmed.substring(0, space);
    final value = trimmed.substring(space + 1).trim();
    if (value.isEmpty) continue;

    switch (key) {
      case 'host':
        hostName = value;
      case 'os':
        operatingSystem = value.replaceAll('"', '');
      case 'kernel':
        kernel = value;
      case 'uptime':
        final seconds = double.tryParse(value.split(' ').first);
        if (seconds != null) uptime = Duration(seconds: seconds.round());
      case 'load':
        final numbers = <double>[
          for (final part in value.split(RegExp(r'\s+')))
            if (double.tryParse(part) case final double number) number,
        ];
        if (numbers.length == 3) load = numbers;
      case 'cpu':
        processors = int.tryParse(value) ?? 0;
      case 'memory':
        final parts = value.split(RegExp(r'\s+'));
        if (parts.length == 2) {
          memoryTotal = int.tryParse(parts[0]) ?? 0;
          memoryAvailable = int.tryParse(parts[1]) ?? 0;
        }
      case 'disk':
        final parts = value.split(RegExp(r'\s+'));
        if (parts.length == 2) {
          diskTotal = int.tryParse(parts[0]) ?? 0;
          diskFree = int.tryParse(parts[1]) ?? 0;
        }
      case 'container':
        if (_containerOf(value, runtime) case final HostContainer container) {
          containers.add(container);
        }
      case 'log':
        if (value.split(' ') case [final name, 'none']) unlogged.add(name);
      case 'tunnel':
        switch (value.split(' ')) {
          case [final name, 'log']:
            startupLogged.add(name);
          case [final name, 'down', final interface]:
            downInterfaces[name] = interface;
        }
      case 'image':
        if (_imageOf(value) case (final name, final image)) {
          images[name] = image;
        }
      case 'port':
        if (_portOf(value) case final HostPort port) ports.add(port);
      case 'firewall':
        firewall = switch (value) {
          'ufw Status: active' || 'pf Enabled' => HostFirewall.active,
          'ufw Status: inactive' || 'pf Disabled' => HostFirewall.inactive,
          _ => HostFirewall.unreadable,
        };
      case 'interface':
        if (_interfaceOf(value) case final HostInterface adapter) {
          interfaces.add(adapter);
        }
    }
  }

  return HostStatus(
    hostName: hostName,
    operatingSystem: operatingSystem,
    kernel: kernel,
    uptime: uptime,
    load: load,
    processors: processors,
    memoryTotal: memoryTotal,
    memoryAvailable: memoryAvailable,
    diskTotal: diskTotal,
    diskFree: diskFree,
    containers: [
      for (final container in containers)
        HostContainer(
          name: container.name,
          running: container.running,
          status: container.status,
          logCommand: startupLogged.contains(container.name)
              ? _startupLogCommand(container.name)
              : container.logCommand,
          restartCommand: container.restartCommand,
          keepsLog:
              !unlogged.contains(container.name) ||
              startupLogged.contains(container.name),
          image: container.running ? images[container.name] : null,
          downInterface: container.running
              ? downInterfaces[container.name]
              : null,
        ),
    ],
    ports: ports,
    firewall: firewall,
    interfaces: interfaces,
  );
}

HostContainer? _containerOf(String value, ContainerRuntime runtime) {
  final parts = value.split('\t');
  if (parts.length < 2) return null;
  final name = parts[0].trim();
  if (name.isEmpty) return null;
  final commands = _containerCommands(runtime, name);
  return HostContainer(
    name: name,
    running: parts[1].trim() == 'running',
    status: parts.length > 2 ? parts[2].trim() : parts[1].trim(),
    logCommand: commands.log,
    restartCommand: commands.restart,
  );
}

/// `name, created, system, core`. A system that did not answer is no image.
(String, ContainerImage)? _imageOf(String value) {
  final parts = value.split('\t');
  if (parts.length < 3) return null;
  final system = parts[2].trim();
  if (parts[0].trim().isEmpty || system.isEmpty) return null;
  final core = parts.length > 3
      ? RegExp(r'^Xray (\S+)').firstMatch(parts[3].trim())?.group(1)
      : null;
  final labels = parts.length > 4
      ? [for (final label in parts[4].split('|')) _labelOf(label)]
      : const <String?>[];
  return (
    parts[0].trim(),
    ContainerImage(
      system: system,
      // Docker prints nanoseconds, DateTime reads six digits.
      builtAt: DateTime.tryParse(
        parts[1].trim().replaceFirstMapped(
          RegExp(r'(\.\d{6})\d+'),
          (match) => match.group(1) ?? '',
        ),
      ),
      core: core,
      awgEngine: labels.elementAtOrNull(0),
      awgPatch: int.tryParse(labels.elementAtOrNull(1) ?? ''),
      go: labels.elementAtOrNull(2),
    ),
  );
}

/// An absent label prints empty, or `<no value>` on some Docker and Podman.
String? _labelOf(String printed) {
  final label = printed.trim();
  return label.isEmpty || label == '<no value>' ? null : label;
}

HostPort? _portOf(String value) {
  final parts = value.split(RegExp(r'\s+'));
  if (parts.length < 2) return null;
  final local = parts[1];
  final colon = local.lastIndexOf(':');
  if (colon < 0) return null;
  final port = int.tryParse(local.substring(colon + 1));
  if (port == null) return null;

  return HostPort(
    transport: parts[0],
    port: port,
    address: local.substring(0, colon),
    process: parts.length > 2 ? _processOf(parts[2]) : '',
  );
}

/// `ss` names the process inside `users:((...))`, `sockstat` names it bare.
String _processOf(String users) => users.startsWith('users:')
    ? RegExp(r'\(\("([^"]+)"').firstMatch(users)?.group(1) ?? ''
    : users;

HostInterface? _interfaceOf(String value) {
  final parts = value.split(RegExp(r'\s+'));
  if (parts.length < 3) return null;
  final received = int.tryParse(parts[1]);
  final sent = int.tryParse(parts[2]);
  if (received == null || sent == null) return null;
  return HostInterface(
    name: parts[0],
    receivedBytes: received,
    sentBytes: sent,
  );
}

/// Otherwise a `ping` with no count would hold the session for half an hour.
const Duration _consoleCommandCeiling = Duration(minutes: 2);

/// One console line, bounded on the machine and quoted as one shell argument.
/// [tag] rides as an unused `$1`, so that [consoleStopCommandOf] finds the
/// line's processes by their command line.
String consoleCommandOf(String command, {required String tag}) {
  final quoted = command.trim().replaceAll("'", r"'\''");
  return "timeout --signal=INT ${_consoleCommandCeiling.inSeconds} "
      "sh -c '$quoted' sh ${_consoleMark(tag)} 2>&1";
}

/// Interrupts `timeout`, which hands the signal to its whole process group.
String consoleStopCommandOf(String tag) =>
    'pkill -INT -f -- ${_consoleMark(tag)}';

String _consoleMark(String tag) {
  if (!RegExp(r'^[0-9a-z]+$').hasMatch(tag)) {
    throw ArgumentError.value(tag, 'tag', 'letters and digits only');
  }
  return 'verqis-console-$tag';
}
