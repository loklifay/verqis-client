import 'dart:io';

import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/json_read.dart';
import '../../ssh/ssh_session.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';
import 'scanner_networks.dart';

/// Drops new connections from [scannerNetworks] to anything on the machine.
/// In `mangle PREROUTING`, the one chain that both the machine's own ports and
/// those Docker publishes pass with the connection state known.
final class AntiscanPatch implements ServerPatch {
  const AntiscanPatch();

  static const String tag = 'verqis-scan';

  /// Addresses never dropped: those the owner applied the patch from.
  static const String allowedKey = 'allowed';
  static const int maxAllowed = 16;

  @override
  ServerPatchId get id => ServerPatchId.antiscan;

  @override
  PatchControl get control => PatchControl.toggle;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final client = await context.session.run(r'echo "$SSH_CLIENT"');
    final allowed = allowedWith(context.settings, client.stdout);
    return PatchApplication(
      settings: {allowedKey: allowed},
      hostHook: hostHook(context.containerName, allowed),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.run(
      'sudo sh -c ${quoteForShell(teardown(context.containerName))}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final rules = await context.session.run(
      'sudo iptables -t mangle -S PREROUTING 2>/dev/null || true',
    );
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// The latest address first, [sshClient] being the server's `SSH_CLIENT`.
  static List<String> allowedWith(
    Map<String, Object?> settings,
    String sshClient,
  ) => {
    for (final text in [
      sshClient.trim().split(' ').first.replaceFirst('::ffff:', ''),
      ...readStringList(settings, allowedKey),
    ])
      if (InternetAddress.tryParse(text) != null) text,
  }.take(maxAllowed).toList();

  /// One per container, so that removing the patch from one leaves the others.
  /// Chain names end at 28 characters.
  static String chainOf(String container) =>
      '$tag-${container.replaceFirst(RegExp('^(amnezia|verqis)-'), '')}';

  static String hostHook(String container, List<String> allowed) {
    final chain = chainOf(container);
    String lay(String binary, List<String> networks, List<String> exempt) =>
        '''
$binary-restore --noflush <<'RULES'
*mangle
:$chain - [0:0]
${[for (final address in exempt) '-A $chain -s $address -j RETURN', for (final network in networks) '-A $chain -s $network -j DROP', 'COMMIT'].join('\n')}
RULES''';
    String jump(String binary) =>
        '$binary -t mangle -I PREROUTING 1 -m conntrack --ctstate NEW '
        '-m comment --comment "$tag:$container:" -j $chain';

    return '''
#!/bin/sh
# Written by the Verqis client: known scanners reach nothing on this machine.

$dropTaggedHelper
$dropTagged6Helper
${lay('iptables', scannerNetworks, [for (final address in allowed)
      if (!address.contains(':')) address])}
[ \$? -eq 0 ] || exit 1
${dropTaggedRules('mangle', 'PREROUTING', tag, container)}
${jump('iptables')}

command -v ip6tables-restore > /dev/null 2>&1 || exit 0
${lay('ip6tables', scannerNetworks6, [for (final address in allowed)
      if (address.contains(':')) address])}
[ \$? -eq 0 ] || exit 0
${dropTaggedRules('mangle', 'PREROUTING', tag, container, secondFamily: true)}
${jump('ip6tables')}
''';
  }

  static String teardown(String container) {
    final chain = chainOf(container);
    return '''
$dropTaggedHelper
$dropTagged6Helper
${dropTaggedRules('mangle', 'PREROUTING', tag, container)}
${dropTaggedRules('mangle', 'PREROUTING', tag, container, secondFamily: true)}
for binary in iptables ip6tables; do
  "\$binary" -t mangle -F $chain 2>/dev/null
  "\$binary" -t mangle -X $chain 2>/dev/null
done
exit 0
''';
  }
}
