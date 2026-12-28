import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/port_forwarding.dart';
import '../../../domain/server/server_patch.dart';
import '../../config/port_range_codec.dart';
import '../../config/protocol_codec.dart';
import '../../ssh/ssh_session.dart';
import '../host_ports.dart';
import '../iptables_rules.dart';
import '../legacy_names.dart';
import '../server_patch.dart';

/// Gives a container a band of public ports: one host `DNAT` rule maps the
/// band onto its published port, so the container and issued configs stay
/// untouched.
final class PortRangePatch implements ServerPatch {
  const PortRangePatch();

  static const String tag = portRangeRuleTag;

  @override
  ServerPatchId get id => ServerPatchId.portRange;

  @override
  PatchControl get control => PatchControl.withScreen;

  /// Not XRay: its value lies in standing on 443.
  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async {
    final range = decodePortRange(context.settings);
    if (range == null) return const PatchPrecheck.ready();
    if (await portPublisherOn(context.session) == PortPublisher.unknown) {
      return const PatchPrecheck.blocked(PatchFailureReason.runtimeNotDocker);
    }

    if (stockPortOf(context.container) == null) {
      return const PatchPrecheck.blocked(
        PatchFailureReason.containerUnreachable,
      );
    }
    final conflict = await portConflictOn(context.session, [
      range.ports,
    ], ownTags: ruleTagsOf(tag, context.containerName));
    if (conflict != null) {
      return PatchPrecheck.blocked(
        PatchFailureReason.portInUse,
        detail: conflict,
      );
    }

    return const PatchPrecheck.ready(notices: {PatchNotice.internetExposure});
  }

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final range = decodePortRange(context.settings);
    final port = stockPortOf(context.container);
    if (range == null || port == null) {
      await remove(context);
      return const PatchApplication();
    }

    return PatchApplication(
      settings: encodePortRange(range),
      hostHook: _hostHook(context.containerName, range.ports, port),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.run(
      'sudo sh -c ${quoteForShell(_dropAll(context.containerName))}',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    if (decodePortRange(context.settings) == null) {
      return ServerPatchState.absent;
    }

    final rules = await context.session.run(preroutingRules);
    if (rules.stdout.trim().isEmpty) return ServerPatchState.unknown;
    return hasTaggedRule(rules.stdout, tag, context.containerName)
        ? ServerPatchState.applied
        : ServerPatchState.absent;
  }

  /// Terminated, since `amnezia-awg` is a prefix of `amnezia-awg2`.
  static String _ruleTag(String container) => '$tag:$container:';

  /// No filter rules: after translation the packet takes Docker's own path.
  static String _hostHook(String container, PortRange band, int port) =>
      '''
#!/bin/sh
# Written by the Verqis client: the port range patch for $container.

$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}

${containerAddressLookup(container, publishedPort: port)}
$uplinkLookup
iptables -t nat -A PREROUTING -i "\$uplink" -p udp --dport ${band.rulePorts} \\
  -m comment --comment "${_ruleTag(container)}" \\
  -j DNAT --to-destination "\$address:$port"
''';

  static String _dropAll(String container) =>
      '''
$dropTaggedHelper
${dropTaggedRules('nat', 'PREROUTING', tag, container)}
exit 0
''';
}
