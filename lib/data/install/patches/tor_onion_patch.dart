import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../ssh/ssh_session.dart';
import '../container_daemon.dart';
import '../container_paths.dart';
import '../iptables_rules.dart';
import '../legacy_names.dart';
import '../server_patch.dart';
import '../xray_server_apply.dart';

/// Opens `.onion` sites in an ordinary browser through a Tor client inside the
/// container. Each container runs its own Tor, as a virtual address means
/// something only to the Tor that handed it out.
final class TorOnionPatch implements ServerPatch, LiveStatusPatch {
  const TorOnionPatch();

  static const String tag = 'verqis-tor';

  static const String directory = '$verqisDirectory/tor-onion';
  static const String pidPath = '$directory/tor.pid';
  static const String logPath = '$directory/notice.log';

  static const int dnsPort = 9053;
  static const int transPort = 9040;

  /// Inside CGNAT, which the local-network bypass leaves in the tunnel, unlike
  /// the private ranges Tor's own documentation suggests.
  static const String virtualNetwork = '100.127.0.0/16';

  /// The last label `onion` and the root: `\x05onion\x00`.
  static const String onionSuffixHex = '056f6e696f6e00';

  @override
  ServerPatchId get id => ServerPatchId.torOnion;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final tunnel = context.tunnelInterface.isNotEmpty;
    if (tunnel && !await _canRedirect(context)) {
      return const PatchPrecheck.blocked(PatchFailureReason.torUnavailable);
    }
    final present = await _hasTor(context);
    if (present == null) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerUnreachable,
      );
    }
    final ready = PatchPrecheck.ready(
      notices: !tunnel && await _xrayUnrouted(context)
          ? const {PatchNotice.containerRestart}
          : const {},
    );
    if (present || !context.applying) return ready;

    await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"$_installTor" 2>/dev/null',
    );
    return await _hasTor(context) ?? false
        ? ready
        : const PatchPrecheck.blocked(PatchFailureReason.torMissing);
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    if (context.tunnelInterface.isEmpty && await _xrayUnrouted(context)) {
      await applyXrayServerConfig(
        context.session,
        context.docker,
        await _xrayConfig(context),
      );
    }
    return PatchApplication(
      containerHook: containerHook(
        context.containerName,
        context.tunnelInterface,
      ),
    );
  }

  /// The XRay route stays: every write lays it, and without Tor it leads
  /// where `.onion` led before.
  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.runScriptInContainer(
      context.containerName,
      '#!/bin/sh\n${_teardown(context.containerName)}',
    );
  }

  /// Applied only with both halves: a route without Tor leads nowhere.
  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_probeScript)}',
    );
    if (!answer.stdout.contains('tor=')) return ServerPatchState.unknown;
    final routed = context.tunnelInterface.isEmpty
        ? await _xrayRouted(context)
        : hasTaggedRule(answer.stdout, tag, context.containerName);
    return routed && answer.stdout.contains('tor=running')
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  @override
  Future<PatchLiveStatus?> liveStatus(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_bootstrapScript)}',
    );
    if (!answer.stdout.contains('tor_log=read')) return null;
    return torBootstrapOf(answer.stdout);
  }

  /// Null when the container did not answer.
  Future<bool?> _hasTor(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"command -v tor > /dev/null && echo tor=1 || echo tor=0" 2>/dev/null',
    );
    if (!answer.stdout.contains('tor=')) return null;
    return answer.stdout.contains('tor=1');
  }

  Future<bool> _canRedirect(ServerPatchContext context) async {
    final result = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '${quoteForShell(_redirectProbeScript)}',
    );
    return result.stdout.contains('redirectable');
  }

  Future<String> _xrayConfig(ServerPatchContext context) => context.session
      .readTextFromContainer(context.containerName, xrayContainerPaths.config);

  /// False without `server.json`: its first write carries the route anyway.
  Future<bool> _xrayUnrouted(ServerPatchContext context) async {
    final text = await _xrayConfig(context);
    return text.trim().isNotEmpty && withOnionRouted(text) != text;
  }

  /// Takes an older client's route too, which the next write replaces.
  Future<bool> _xrayRouted(ServerPatchContext context) async {
    final text = await _xrayConfig(context);
    return text.trim().isEmpty || isOnionRouted(text);
  }

  static String _tagOf(String container) => '$tag:$container:';

  static const String _installTor = 'apk add --no-cache tor > /dev/null 2>&1';

  static final String _probeScript =
      '''
iptables -t nat -S PREROUTING 2>/dev/null
${pickEitherPath('pid', pidPath)}
if [ -f "\$pid" ] && kill -0 "\$(cat "\$pid")" 2>/dev/null; then
  echo tor=running
else
  echo tor=stopped
fi
''';

  static final String _bootstrapScript =
      '''
${pickEitherPath('log', logPath)}
grep -E 'Bootstrapped [0-9]+%|Problem bootstrapping' "\$log" 2>/dev/null | tail -n 1
echo tor_log=read
''';

  static const String _redirectProbeScript =
      '''
iptables -t nat -N verqis-tor-test 2>/dev/null
iptables -t nat -A verqis-tor-test -p udp --dport 53 -m string --algo bm \\
  --icase --hex-string '|$onionSuffixHex|' -j REDIRECT --to-ports $dnsPort \\
  2>/dev/null && echo redirectable
iptables -t nat -F verqis-tor-test 2>/dev/null
iptables -t nat -X verqis-tor-test 2>/dev/null
exit 0
''';

  /// Re-run at every container start. Behind a tunnel Tor listens on its
  /// address alone, which is where `REDIRECT` from that interface delivers.
  /// For XRay on loopback, where its SOCKS outbound dials.
  static String containerHook(String container, String tunnelInterface) {
    final tunnel = tunnelInterface.isNotEmpty;
    return '''
#!/bin/sh
# Written by the Verqis client: .onion sites are reached through Tor.
dir=$directory
command -v tor > /dev/null 2>&1 || $_installTor || exit 0
${tunnel ? _gatewayOf(tunnelInterface) : ''}
${stopDaemon('tor.pid')}
mkdir -p "\$dir/data"
chmod 700 "\$dir/data"
: > "\$dir/notice.log"
cat > "\$dir/torrc" << EOF
DataDirectory \$dir/data
PidFile \$dir/tor.pid
Log notice file \$dir/notice.log
${tunnel ? _transparentPorts : 'SocksPort 127.0.0.1:$xrayOnionSocksPort'}
EOF
if id tor > /dev/null 2>&1; then
  echo 'User tor' >> "\$dir/torrc"
  chown -R tor "\$dir"
fi
tor -f "\$dir/torrc" --RunAsDaemon 1 > /dev/null 2>&1
${tunnel ? _redirects(container, tunnelInterface) : ''}''';
  }

  static String _gatewayOf(String tunnelInterface) =>
      '''
gateway=\$(ip -4 -o addr show dev $tunnelInterface | awk '{print \$4}' | cut -d/ -f1 | head -n 1)
[ -n "\$gateway" ] || exit 0''';

  static const String _transparentPorts =
      '''
SocksPort 0
AutomapHostsOnResolve 1
AutomapHostsSuffixes .onion
VirtualAddrNetworkIPv4 $virtualNetwork
DNSPort \$gateway:$dnsPort NoPreferIPv6Automap
TransPort \$gateway:$transPort''';

  static String _redirects(String container, String tunnelInterface) =>
      '''

$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}
${dnsNameRedirect(tunnelInterface: tunnelInterface, nameHex: onionSuffixHex, port: dnsPort, comment: _tagOf(container))}
iptables -t nat -A PREROUTING -i $tunnelInterface -p tcp -d $virtualNetwork \\
  -m comment --comment "${_tagOf(container)}" -j REDIRECT --to-ports $transPort
''';

  static String _teardown(String container) =>
      '''
dir=$directory
${stopDaemon('tor.pid')}
rm -rf "\$dir"
$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}
exit 0
''';
}

final RegExp _bootstrapped = RegExp(r'Bootstrapped (\d+)%');
final RegExp _stuckAt = RegExp(r'Problem bootstrapping\. Stuck at (\d+)%');

/// Reads the last bootstrap line of Tor's notice log. Nothing yet is 0 %.
TorBootstrap torBootstrapOf(String log) {
  for (final line in log.split('\n').reversed) {
    if (_stuckAt.firstMatch(line)?.group(1) case final String percent) {
      return TorBootstrap(percent: int.parse(percent), stuck: true);
    }
    if (_bootstrapped.firstMatch(line)?.group(1) case final String percent) {
      return TorBootstrap(percent: int.parse(percent));
    }
  }
  return const TorBootstrap(percent: 0);
}
