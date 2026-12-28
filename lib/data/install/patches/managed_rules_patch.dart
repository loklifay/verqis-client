import 'dart:convert';

import '../../../core/errors.dart';
import '../../../domain/protocol/vpn_protocol.dart';
import '../../../domain/server/server_patch.dart';
import '../../../domain/traffic/managed_rules.dart';
import '../../config/managed_rules_codec.dart';
import '../legacy_names.dart';
import '../server_patch.dart';
import '../tunnel_emitter.dart';
import 'tunnel_responder_patch.dart';

/// The rule set the owner keeps for the keys of this container, laid beside
/// the container's responder, which answers it on `/rules`. The set rides in
/// the hook, so a recreated container answers it again.
final class ManagedRulesPatch implements ServerPatch {
  const ManagedRulesPatch();

  static const int port = TunnelResponderPatch.port;

  static const String _document = TunnelResponderPatch.rulesDocument;

  /// Where an older client kept the set with a responder of its own.
  static const String _legacyDirectory = '$verqisDirectory/managed-rules';

  /// Bracketed, otherwise `pkill -f` would match its own shell.
  static const String _legacyPattern = "'[m]anaged-rules/serve'";

  @override
  ServerPatchId get id => ServerPatchId.managedRules;

  @override
  PatchControl get control => PatchControl.withScreen;

  @override
  Set<DockerContainer> get containers => DockerContainer.wireGuardFamily;

  @override
  Future<PatchPrecheck> precheck(ServerPatchContext context) async =>
      const PatchPrecheck.ready();

  @override
  Future<PatchApplication> apply(ServerPatchContext context) async {
    final address = await readTunnelAddress(
      session: context.session,
      container: context.docker,
    );
    if (address == null) {
      throw const PatchFailure(PatchFailureReason.containerUnreachable);
    }
    final source = ManagedRulesSource(address: address, port: port);
    final document = managedRulesDocumentOf(context.settings);
    return PatchApplication(
      settings: {
        ...encodeManagedRulesSource(source),
        ManagedRulesKeys.document: document,
      },
      containerHook: _containerHook(document),
    );
  }

  @override
  Future<void> remove(ServerPatchContext context) async {
    await context.session.runScriptInContainer(
      context.containerName,
      '#!/bin/sh\n$_dropLegacy\nrm -f $_document\nexit 0\n',
    );
  }

  @override
  Future<ServerPatchState> probe(ServerPatchContext context) async {
    final answer = await context.session.run(
      'sudo docker exec -i ${context.containerName} sh -c '
      '"{ test -f $_document || pgrep -f $_legacyPattern >/dev/null; } '
      '&& echo answering || echo silent"',
    );
    if (answer.stdout.contains('answering')) return ServerPatchState.applied;
    return answer.stdout.contains('silent')
        ? ServerPatchState.absent
        : ServerPatchState.unknown;
  }

  static const String _dropLegacy =
      'pkill -f $_legacyPattern\nrm -rf $_legacyDirectory';

  static String _containerHook(String document) {
    final rules = base64.encode(utf8.encode(document));
    return '''
#!/bin/sh
# Written by the Verqis client: the rules for devices, inside the tunnel only.
$_dropLegacy
mkdir -p ${TunnelResponderPatch.directory}
echo '$rules' | base64 -d > $_document
''';
  }
}
