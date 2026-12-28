import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../dns_configurator.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';

/// Refuses the server's own Docker networks and the cloud's service addresses
/// to every access of the container. XRay needs none of it: its `freedom`
/// already refuses private addresses.
final class InnerNetworkPatch implements ServerPatch {
  const InnerNetworkPatch();

  static const String tag = 'verqis-inner';
  static const String chain = 'verqis-inner';

  /// Where a cloud machine asks for its own data, keys to the account included:
  /// link-local everywhere, and Azure's and Amazon's addresses outside it.
  static const List<String> cloudAddresses = [
    '169.254.0.0/16',
    '168.63.129.16',
  ];
  static const List<String> cloudAddresses6 = ['fd00:ec2::254'];

  @override
  ServerPatchId get id => ServerPatchId.innerNetwork;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async =>
      PatchApplication(
        containerHook: containerHook(
          context.containerName,
          context.tunnelInterface,
        ),
      );

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.runScriptInContainer(
      context.containerName,
      teardown(context.containerName),
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final rules = await context.session.run(
      'sudo docker exec -i ${context.containerName} '
      'iptables -S FORWARD 2>/dev/null',
    );
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// The networks are read at every start, as Docker may renumber them. Only a
  /// new connection is judged: the answers of a forwarded port go to the
  /// bridge, and what a rule here redirected goes where that rule says.
  static String containerHook(String container, String tunnelInterface) =>
      '''
#!/bin/sh
# Written by the Verqis client: the tunnel does not lead into this server's
# own networks.

$dropTaggedHelper
$dropTagged6Helper
networks() {
  ip "\$1" route show 2>/dev/null \\
    | awk '\$1 ~ /\\// && \$2 == "dev" && \$3 ~ /^eth/ && \$1 !~ /^fe80/ { print \$1 }'
}
lay() {
  binary=\$1
  shift
  "\$binary" -N $chain 2>/dev/null
  "\$binary" -F $chain || return 1
  "\$binary" -A $chain -m conntrack --ctstate ESTABLISHED,RELATED,DNAT -j RETURN || return 1
  [ "\$binary" = ip6tables ] || "\$binary" -A $chain -d ${AmneziaDns.address} -j RETURN || return 1
  for network in "\$@"; do
    "\$binary" -A $chain -d "\$network" -j REJECT || return 1
  done
}

lay iptables ${cloudAddresses.join(' ')} \$(networks -4) || exit 1
${dropTaggedRules('filter', 'FORWARD', tag, container)}
${_jump('iptables', container, tunnelInterface)} || exit 1

if command -v ip6tables > /dev/null 2>&1 \\
  && lay ip6tables ${cloudAddresses6.join(' ')} \$(networks -6) 2>/dev/null; then
${dropTaggedRules('filter', 'FORWARD', tag, container, secondFamily: true)}
${_jump('ip6tables', container, tunnelInterface)}
fi
exit 0
''';

  /// Ahead of the accept rule the stock `start.sh` lays.
  static String _jump(String binary, String container, String tunnel) =>
      '$binary -I FORWARD 1 -i $tunnel '
      '-m comment --comment "$tag:$container:" -j $chain';

  static String teardown(String container) =>
      '''
#!/bin/sh
$dropTaggedHelper
$dropTagged6Helper
${dropTaggedRules('filter', 'FORWARD', tag, container)}
${dropTaggedRules('filter', 'FORWARD', tag, container, secondFamily: true)}
for binary in iptables ip6tables; do
  "\$binary" -F $chain 2>/dev/null
  "\$binary" -X $chain 2>/dev/null
done
exit 0
''';
}
