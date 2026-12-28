import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/json_read.dart';
import '../../config/protocol_codec.dart';
import '../../ssh/ssh_session.dart';
import '../iptables_rules.dart';
import '../server_patch.dart';

/// Sends this container's traffic out through one chosen address of the
/// machine, and hands that address to its clients. The SNAT rule sits on the
/// host, ahead of Docker's `MASQUERADE`. The address must already be on the machine.
final class OutboundAddressPatch implements ServerPatch {
  const OutboundAddressPatch();

  static const String tag = 'verqis-outbound';

  static const String addressKey = 'address';

  /// Whether the egress address is kept off the keys, so a leaked exit address
  /// (issue amnezia-client#2457) burns the egress and not the entrance. See
  /// [endpointAddressOf].
  static const String separateEgressKey = 'separateEgress';

  @override
  ServerPatchId get id => ServerPatchId.outboundAddress;

  @override
  PatchControl get control => PatchControl.withScreen;

  @override
  Set<DockerContainer> get containers => const {
    ...DockerContainer.wireGuardFamily,
    DockerContainer.xray,
    DockerContainer.ssXray,
    DockerContainer.openVpn,
  };

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final address = addressOf(context.settings);
    if (address == null) return const PatchPrecheck.ready();
    // netavark masquerades in its own table, in an order nobody sets.
    if (await portPublisherOn(context.session) != PortPublisher.docker) {
      return const PatchPrecheck.blocked(PatchFailureReason.runtimeNotDocker);
    }

    // The kernel accepts SNAT to an address it does not hold, and no reply comes back.
    final held = await hostAddresses(context.session);
    if (!held.contains(address)) {
      return PatchPrecheck.blocked(
        PatchFailureReason.addressNotOnHost,
        detail: address,
      );
    }

    return const PatchPrecheck.ready(notices: {PatchNotice.reissueConfigs});
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final address = addressOf(context.settings);
    if (address == null) {
      await remove(context);
      return const PatchApplication();
    }

    return PatchApplication(
      settings: {
        addressKey: address,
        if (separatesEgress(context.settings)) separateEgressKey: true,
      },
      hostHook: _hostHook(context, address),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.run(
      'sudo sh -c ${quoteForShell('''
$dropTaggedHelper
${dropTaggedRules('nat', 'POSTROUTING', tag, context.containerName)}
exit 0
''')}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    if (addressOf(context.settings) == null) return ServerPatchState.absent;

    final rules = await context.session.run(
      'sudo iptables -t nat -S POSTROUTING 2>/dev/null || true',
    );
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// Null while the container leaves the way the machine does.
  static String? addressOf(Map<String, Object?> settings) {
    final address = readString(settings, addressKey)?.trim();
    return address == null || address.isEmpty ? null : address;
  }

  /// Whether the chosen egress address is kept off the keys the clients get.
  static bool separatesEgress(Map<String, Object?> settings) =>
      readBool(settings, separateEgressKey) ?? false;

  static String _tagOf(String container) => '$tag:$container:';

  /// Looks the addresses up on every run, as they change on recreation. One
  /// rule per network the container is on: which of them carries its way out
  /// is Docker's choice, and a rule on another one would never match.
  static String _hostHook(ServerPatchContext context, String address) =>
      '''
#!/bin/sh
# Written by the Verqis client: ${context.containerName} leaves the machine
# through $address.

$dropTaggedHelper
${containerAddressLookup(context.containerName)}
$uplinkLookup
${dropTaggedRules('nat', 'POSTROUTING', tag, context.containerName)}
sources=\$(docker inspect -f \\
  '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "\$container" \\
  2>/dev/null)
for source in \${sources:-\$address}; do
  iptables -t nat -I POSTROUTING -s "\$source" -o "\$uplink" \\
    -m comment --comment "${_tagOf(context.containerName)}$address" \\
    -j SNAT --to-source $address
done
''';
}

/// The public name, the original's cascade relay, the pinned outbound address,
/// the host, in that order. A separate-egress patch keeps its address off the
/// keys, and a name resolving elsewhere undoes the pinning.
String endpointAddressOf(Server server, ContainerConfig container) {
  final settings = container.settingsOfPatch(ServerPatchId.outboundAddress);
  final handedToClients = OutboundAddressPatch.separatesEgress(settings)
      ? null
      : OutboundAddressPatch.addressOf(settings);
  return server.publicHost ??
      cascadeOf(container.protocolConfig.server).host ??
      handedToClients ??
      server.hostName;
}
