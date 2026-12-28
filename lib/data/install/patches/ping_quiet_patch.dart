import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../legacy_names.dart';
import '../patch_host_hooks.dart';
import '../server_patch.dart';

/// Keeps the machine from answering `ping`, which breaks uptime monitoring.
/// Only the echo is dropped on IPv6: ICMPv6 also carries neighbour discovery.
final class PingQuietPatch implements ServerPatch {
  const PingQuietPatch();

  /// Spelled as the original's, so removal takes that one away too.
  static const String rule = '-p icmp --icmp-type echo-request -j DROP';
  static const String ruleV6 =
      '-p ipv6-icmp --icmpv6-type echo-request -j DROP';

  @override
  ServerPatchId get id => ServerPatchId.pingQuiet;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    return const PatchPrecheck.ready();
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async =>
      const PatchApplication(hostHook: _hostHook);

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.run(_removal('iptables', rule));
    await context.session.run(_removal('ip6tables', ruleV6));
  }

  /// The hook first: the rule alone may be the install script's.
  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final trace = await context.session.run(
      '${testEitherPath('-f', PatchHostHooks.hookPath(context.containerName, id))} '
      '&& echo present || true',
    );
    if (!trace.stdout.contains('present')) return ServerPatchState.absent;

    final rules = await context.session.run(
      'sudo iptables -C INPUT $rule 2>/dev/null && echo quiet || echo answering',
    );
    if (rules.stdout.contains('quiet')) return ServerPatchState.applied;
    return rules.stdout.contains('answering')
        ? ServerPatchState.absent
        : ServerPatchState.unknown;
  }

  /// Every copy: an unchecked append may have left several.
  static String _removal(String command, String rule) =>
      'while sudo $command -D INPUT $rule 2>/dev/null; do :; done; true';

  /// `-C ... || -A ...` is safe here, as the rule has no argument that changes.
  static const String _hostHook =
      '''
#!/bin/sh
# Written by the Verqis client: the machine does not answer ping.

iptables -C INPUT $rule 2>/dev/null || iptables -A INPUT $rule
command -v ip6tables > /dev/null 2>&1 || exit 0
ip6tables -C INPUT $ruleV6 2>/dev/null || ip6tables -A INPUT $ruleV6
''';
}
