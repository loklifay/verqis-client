import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/config_keys.dart';
import '../../config/json_read.dart';
import '../../config/xray_settings.dart';
import '../../ssh/ssh_session.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';

/// Caps new connections per address and second. A REALITY inbound holds two
/// descriptors without a deadline per connection that never sends a ClientHello.
/// On the host in `DOCKER-USER`, as a published port never passes `INPUT`.
final class ConnectionRatePatch implements ServerPatch {
  const ConnectionRatePatch();

  static const String tag = 'verqis-rate';

  /// Far above browsing and below the 34 a second seen to take a server down.
  /// The burst lets a page opening a hundred connections pass whole.
  static const int perSecond = 20;
  static const int burst = 200;

  static const String probeChain = 'AMNEZIA_RATE_PROBE';

  @override
  ServerPatchId get id => ServerPatchId.connectionRate;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {DockerContainer.xray};

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    if (!await _canCount(context)) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.connectionRateUnavailable,
      );
    }
    return const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async =>
      PatchApplication(hostHook: _hostHook(context));

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.run(
      'sudo sh -c ${quoteForShell('''
$dropTaggedHelper
${dropTaggedRules('filter', 'DOCKER-USER', tag, context.containerName)}
exit 0
''')}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final rules = await context.session.run(
      'sudo iptables -S DOCKER-USER 2>/dev/null || true',
    );
    // Even an empty chain prints its `-N` line.
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// Writes the rule into a throwaway chain: `--help` answers only about the
  /// extension on disk, not whether the kernel takes it.
  Future<bool> _canCount(ServerPatchContext context) async {
    final result = await context.session.run(
      'sudo sh -c ${quoteForShell(_probeScript)}',
    );
    return result.stdout.contains('countable');
  }

  static String _tagOf(String container) => '$tag:$container:';

  static String _portOf(ServerPatchContext context) =>
      readString(context.container.protocolConfig.server, ConfigKeys.port) ??
      XrayDefaults.port;

  /// One hashlimit table per container, as rules sharing one must agree.
  static String _tableOf(String container) {
    const int limit = 15;
    final name = 'amn-$container';
    return name.length <= limit ? name : name.substring(0, limit);
  }

  static const String _probeScript =
      '''
iptables -S DOCKER-USER > /dev/null 2>&1 || exit 0
iptables -N $probeChain 2>/dev/null
iptables -A $probeChain -p tcp -m hashlimit --hashlimit-name amn-probe \\
  --hashlimit-mode srcip --hashlimit-above $perSecond/sec -j DROP 2>/dev/null \\
  && echo countable
iptables -F $probeChain 2>/dev/null
iptables -X $probeChain 2>/dev/null
exit 0
''';

  /// Relaid at boot, since the uplink may be renamed between boots.
  static String _hostHook(ServerPatchContext context) =>
      '''
#!/bin/sh
# Written by the Verqis client: one address opens at most $perSecond
# connections a second to ${context.containerName}.

$dropTaggedHelper
$uplinkLookup
${dropTaggedRules('filter', 'DOCKER-USER', tag, context.containerName)}
iptables -I DOCKER-USER -i "\$uplink" -p tcp --dport ${_portOf(context)} \\
  -m conntrack --ctstate NEW \\
  -m hashlimit --hashlimit-name ${_tableOf(context.containerName)} \\
  --hashlimit-mode srcip --hashlimit-above $perSecond/sec \\
  --hashlimit-burst $burst \\
  -m comment --comment "${_tagOf(context.containerName)}$perSecond" -j DROP
''';
}
